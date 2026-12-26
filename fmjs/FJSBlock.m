//
//  FJSBlock.m
//  FMJS
//
//  Copyright © 2026 Flying Meat Inc. All rights reserved.
//

#import "FJSBlock.h"
#import "FJS.h"
#import "FJSPrivate.h"
#import <Block.h>
#import <objc/runtime.h>

// See https://clang.llvm.org/docs/Block-ABI-Apple.html for what these are.
enum {
    FJSBlockHasCopyDispose = (1 << 25),
    FJSBlockUsesStret      = (1 << 29),
    FJSBlockHasSignature   = (1 << 30),
};

struct FJSFunctionBlockDescriptor {
    unsigned long reserved;
    unsigned long size;
    void (*copy)(void *to, const void *from);
    void (*dispose)(const void *block);
    const char *signature;
    const char *layout;
};

struct FJSFunctionBlock {
    void *isa;
    int flags;
    int reserved;
    void *invoke;
    struct FJSFunctionBlockDescriptor *descriptor;
    CFTypeRef owner; // A FJSBlock.
};

static void FJSFunctionBlockCopy(void *to, const void *from) {
    ((struct FJSFunctionBlock *)to)->owner = CFRetain(((const struct FJSFunctionBlock *)from)->owner);
}

static void FJSFunctionBlockDispose(const void *block) {
    CFRelease(((const struct FJSFunctionBlock *)block)->owner);
}

// The bits which are the same for every block with the same types. These are cached and never go away, since blocks and closures point into them.
@interface FJSBlockType : NSObject {
    @public
    ffi_cif cif;
    ffi_type **argumentTypes; // The first one is the block itself.
    struct FJSFunctionBlockDescriptor descriptor;
}
@end

@implementation FJSBlockType

+ (nullable ffi_type *)ffiTypeForEncoding:(NSString *)type isReturnValue:(BOOL)isReturnValue {
    
    if (![type length]) {
        return NULL;
    }
    
    char c = [type characterAtIndex:0];
    
    if (c == _C_STRUCT_B) {
        return [FJSFFI ffiTypeForStructure:type];
    }
    
    if (c == _C_ID || c == _C_CLASS || c == _C_SEL || c == _C_PTR || c == _C_CHARPTR || FJSTypeEncodingIsNumeric(c) || (c == _C_VOID && isReturnValue)) {
        return [FJSFFI ffiTypeAddressForTypeEncoding:c];
    }
    
    return NULL; // Unions, long doubles, vectors, and so on.
}

+ (nullable instancetype)typeForSymbol:(FJSSymbol *)symbol {
    
    static NSMutableDictionary<NSString *, FJSBlockType *> *types;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        types = [NSMutableDictionary dictionary];
    });
    
    NSMutableString *signature = [NSMutableString stringWithFormat:@"%@@?", [[symbol returnValue] runtimeType]];
    for (FJSSymbol *argument in [symbol arguments]) {
        [signature appendFormat:@"%@", [argument runtimeType]];
    }
    
    @synchronized (types) {
        
        FJSBlockType *type = [types objectForKey:signature];
        if (type) {
            return type;
        }
        
        ffi_type *returnType = [self ffiTypeForEncoding:[[symbol returnValue] runtimeType] isReturnValue:YES];
        if (!returnType) {
            return nil;
        }
        
        unsigned int count = (unsigned int)[[symbol arguments] count] + 1;
        ffi_type **argumentTypes = calloc(count, sizeof(ffi_type *));
        argumentTypes[0] = &ffi_type_pointer;
        
        for (unsigned int idx = 1; idx < count; idx++) {
            argumentTypes[idx] = [self ffiTypeForEncoding:[[[symbol arguments] objectAtIndex:idx - 1] runtimeType] isReturnValue:NO];
            if (!argumentTypes[idx]) {
                free(argumentTypes);
                return nil;
            }
        }
        
        type = [FJSBlockType new];
        type->argumentTypes = argumentTypes; // dealloc frees this if we don't make it to the end.
        
        if (ffi_prep_cif(&type->cif, FFI_DEFAULT_ABI, count, returnType, argumentTypes) != FFI_OK) {
            return nil;
        }
        
        type->descriptor.size      = sizeof(struct FJSFunctionBlock);
        type->descriptor.copy      = FJSFunctionBlockCopy;
        type->descriptor.dispose   = FJSFunctionBlockDispose;
        type->descriptor.signature = strdup([signature UTF8String]);
        
        [types setObject:type forKey:signature];
        
        return type;
    }
}

- (void)dealloc {
    free(argumentTypes);
    free((void *)descriptor.signature);
}

@end


@interface FJSBlock () {
    ffi_closure *_closure;
    JSObjectRef _function;
    JSGlobalContextRef _context;
    FJSBlockType *_type;
    FJSSymbol *_symbol;
    BOOL _complained;
}
@property (weak) FJSRuntime *runtime;
@end

@implementation FJSBlock

static void FJSBlockInvoke(ffi_cif *cif, void *returnLocation, void **arguments, void *userData) {
    
    FJSBlock *block = (__bridge FJSBlock *)userData; // This also keeps us around if the function gets rid of the block we're in.
    id objectToReturn = nil;
    
    @autoreleasepool {
        
        // Whatever happens, don't leave the caller with garbage.
        size_t returnSize = cif->rtype->type == FFI_TYPE_VOID ? 0 : cif->rtype->size;
        memset(returnLocation, 0, returnSize);
        
        @try {
            [block callWithArguments:arguments returnLocation:returnLocation object:&objectToReturn];
        }
        @catch (NSException *e) { // There's no unwinding through a libffi closure.
            memset(returnLocation, 0, returnSize);
            [[block runtime] reportNSException:e];
        }
    }
    
    if (objectToReturn) { // Objects come back from blocks autoreleased, but it can't be in the pool from above.
        CFAutorelease(CFBridgingRetain(objectToReturn));
    }
}

+ (nullable id)blockWithFunction:(FJSValue *)function symbol:(FJSSymbol *)symbol inRuntime:(FJSRuntime *)runtime {
    
    if (@available(macOS 10.15, *)) {
        
        FJSBlockType *type = [FJSBlockType typeForSymbol:symbol];
        if (!type || ![runtime contextRef]) {
            return nil;
        }
        
        FJSBlock *owner = [FJSBlock new];
        owner->_type    = type;
        owner->_symbol  = symbol;
        [owner setRuntime:runtime];
        
        void *invoke = NULL;
        owner->_closure = ffi_closure_alloc(sizeof(ffi_closure), &invoke);
        if (!owner->_closure || ffi_prep_closure_loc(owner->_closure, &type->cif, FJSBlockInvoke, (__bridge void *)owner, invoke) != FFI_OK) {
            return nil;
        }
        
        owner->_function = [function JSObjectRef];
        owner->_context  = JSGlobalContextRetain((JSGlobalContextRef)[runtime contextRef]);
        JSValueProtect(owner->_context, owner->_function);
        [runtime addFunctionBlock:owner];
        
        struct FJSFunctionBlock block;
        memset(&block, 0, sizeof(block));
        block.isa        = &_NSConcreteStackBlock;
        block.flags      = FJSBlockHasCopyDispose | FJSBlockHasSignature;
        block.invoke     = invoke;
        block.descriptor = &type->descriptor;
        block.owner      = (__bridge CFTypeRef)owner;
        
#if defined(__x86_64__)
        if (type->cif.rtype->type == FFI_TYPE_STRUCT && type->cif.rtype->size > 16) {
            block.flags |= FJSBlockUsesStret;
        }
#endif
        
        return (__bridge_transfer id)_Block_copy(&block); // This retains owner, by way of FJSFunctionBlockCopy.
    }
    
    return nil;
}

- (void)dealloc {
    
    [self invalidate];
    
    if (_closure) {
        if (@available(macOS 10.15, *)) {
            ffi_closure_free(_closure);
        }
    }
}

- (void)invalidate {
    
    JSObjectRef function = NULL;
    JSGlobalContextRef context = NULL;
    
    @synchronized (self) {
        function  = _function;
        context   = _context;
        _function = NULL;
        _context  = NULL;
    }
    
    if (context) {
        JSValueUnprotect(context, function);
        JSGlobalContextRelease(context);
    }
}

- (nullable FJSValue *)functionInRuntime:(FJSRuntime *)runtime {
    
    @synchronized (self) {
        return _function ? [FJSValue valueWithJSValueRef:_function inRuntime:runtime] : nil;
    }
}

- (void)callWithArguments:(void **)arguments returnLocation:(void *)returnLocation object:(id __strong *)outObject {
    
    FJSRuntime *runtime = [self runtime];
    __block BOOL called = NO;
    
    // Blocks can be called from any thread.
    [runtime dispatchOnQueue:^{
        
        FJSValue *function = [self functionInRuntime:runtime];
        if (!function) {
            return;
        }
        
        called = YES;
        
        NSMutableArray *values = [NSMutableArray array];
        NSMutableArray<FJSPointer *> *pointers = [NSMutableArray array];
        
        NSUInteger idx = 1; // Skip past the block.
        for (FJSSymbol *symbol in [self->_symbol arguments]) {
            [values addObject:[self valueForArgument:arguments[idx] ofType:self->_type->argumentTypes[idx] symbol:symbol inRuntime:runtime pointers:pointers]];
            idx++;
        }
        
        FJSValue *returned = [[function callWithArguments:values] protect]; // This is nil if the function throws.
        
        // The script might have kept one of these, but what it was pointing to belongs to whoever called us.
        [pointers makeObjectsPerformSelector:@selector(forgetMemory)];
        
        [self returnValue:returned toLocation:returnLocation object:outObject inRuntime:runtime];
        
        [returned unprotect];
    }];
    
    if (!called && !_complained) {
        _complained = YES;
        NSLog(@"A block which calls a JavaScript function was used after its runtime was shut down");
    }
}

- (FJSValue *)valueForArgument:(void *)location ofType:(ffi_type *)ffiType symbol:(FJSSymbol *)symbol inRuntime:(FJSRuntime *)runtime pointers:(NSMutableArray<FJSPointer *> *)pointers {
    
    NSString *runtimeType = [symbol runtimeType];
    char type = [runtimeType characterAtIndex:0];
    
    if (type == _C_STRUCT_B) {
        FJSValue *value = [FJSValue valueWithEmptyStructForSymbol:symbol inRuntime:runtime];
        memcpy([value objectStorage], location, ffiType->size);
        return value;
    }
    
    if (FJSTypeEncodingIsNumeric(type)) {
        FJSObjCValue cv;
        memset(&cv, 0, sizeof(cv));
        cv.type = type;
        memcpy(&cv.value, location, ffiType->size); // Everything in the union starts at the same address.
        if (type == _C_LNG) { // These are 32 bits when they're in an encoding, but not in our union.
            cv.value.longValue = *(int *)location;
        }
        return [FJSValue valueWithCValue:cv inRuntime:runtime];
    }
    
    void *pointer = *(void **)location;
    if (!pointer) {
        return [FJSValue valueWithNullInRuntime:runtime];
    }
    
    if (type == _C_ID) {
        return [FJSValue valueWithInstance:(CFTypeRef)pointer inRuntime:runtime];
    }
    
    if (type == _C_CLASS) {
        return [FJSValue valueWithClass:(__bridge Class)pointer inRuntime:runtime];
    }
    
    if (type == _C_CHARPTR) {
        NSString *string = [NSString stringWithUTF8String:pointer];
        return string ? [FJSValue valueWithString:string inRuntime:runtime] : [FJSValue valueWithNullInRuntime:runtime];
    }
    
    if (type == _C_SEL) {
        return [FJSValue valueWithString:NSStringFromSelector((SEL)pointer) inRuntime:runtime];
    }
    
    if ([runtimeType length] == 2 && FJSTypeEncodingIsNumeric([runtimeType characterAtIndex:1])) {
        // BOOL *stop, usually.
        FJSPointer *p = [FJSPointer pointerToMemory:pointer ofType:[runtimeType characterAtIndex:1]];
        [pointers addObject:p];
        return [FJSValue valueWithInstance:(__bridge CFTypeRef)p inRuntime:runtime];
    }
    
    FJSSymbol *pointerSymbol = [FJSSymbol symbolForCFType:runtimeType];
    if (!pointerSymbol && [runtimeType hasPrefix:@"^{C"] && ![runtimeType hasSuffix:@"=}"]) {
        // ^{CGPathElement=i^{CGPoint}} is a plain old struct, but anything which starts with ^{C is treated as an object.
        pointerSymbol = [FJSSymbol new];
        [pointerSymbol setSymbolType:@"arg"];
        [pointerSymbol setRuntimeType:@"^v"];
    }
    
    FJSValue *value = [FJSValue valueWithPointer:pointer ofType:_C_PTR inRuntime:runtime];
    [value setSymbol:pointerSymbol ? pointerSymbol : symbol];
    return value;
}

- (void)returnValue:(nullable FJSValue *)returned toLocation:(void *)returnLocation object:(id __strong *)outObject inRuntime:(FJSRuntime *)runtime {
    
    FJSSymbol *symbol = [_symbol returnValue];
    char type = [[symbol runtimeType] characterAtIndex:0];
    
    if (!returned || type == _C_VOID || [returned isNull] || [returned isUndefined]) {
        return; // FJSBlockInvoke already filled it in with zeros.
    }
    
    NSString *reason = nil;
    NSMutableArray *coerced = [NSMutableArray array]; // The storage below might belong to something in here.
    FJSValue *converted = [[FJSFFI ffiWithFunction:returned caller:nil arguments:@[] runtime:runtime] convertReturnedValue:returned toSymbol:symbol keepingAlive:coerced reason:&reason];
    if (!converted) {
        [runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        return;
    }
    
    size_t size   = _type->cif.rtype->size;
    void *storage = [converted objectStorageForSymbol:symbol];
    
    if (type == _C_STRUCT_B || type == _C_FLT || type == _C_DBL) {
        memcpy(returnLocation, storage, size);
        return;
    }
    
    if (FJSTypeEncodingIsNumeric(type)) {
        // libffi wants anything smaller than a register to be widened.
        unsigned long long bits = 0;
        memcpy(&bits, storage, size);
        BOOL isSigned = type == _C_CHR || type == _C_SHT || type == _C_INT || type == _C_LNG;
        if (isSigned) {
            int shift = (int)(sizeof(bits) - size) * 8;
            bits = (unsigned long long)((long long)(bits << shift) >> shift);
        }
        *(ffi_arg *)returnLocation = (ffi_arg)bits;
        return;
    }
    
    void *pointer = *(void **)storage;
    
    if (type == _C_CHARPTR && pointer) {
        // This belongs to the FJSValue, which is about to go away.
        NSData *data = [NSData dataWithBytes:pointer length:strlen(pointer) + 1];
        *outObject   = data;
        pointer      = (void *)[data bytes];
    }
    else if (pointer && (type == _C_ID || [FJSSymbol symbolForCFType:[symbol runtimeType]])) {
        *outObject = (__bridge id)pointer;
    }
    
    *(void **)returnLocation = pointer;
}

@end

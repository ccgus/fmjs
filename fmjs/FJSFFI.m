//
//  FJSFFI.m
//  yd
//
//  Created by August Mueller on 8/22/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import "FJS.h"
#import "FJSFFI.h"
#import "FJSPrivate.h"
#import "FJSRuntime.h"
#import "FJSUtil.h"
#import "FJSBlock.h"
#import "TDConglomerate.h"
#import <objc/runtime.h>
#import <dlfcn.h>

@interface FJSFFI ()
@property (weak) FJSValue *f;
@property (weak) FJSValue *caller;
@property (strong) NSArray *args;
@property (weak) FJSRuntime *runtime;
@end

static NSMutableDictionary *FJSFFIStructureLookup;

static BOOL FJSRuntimeTypeIsObject(NSString *runtimeType) {
    return [runtimeType hasPrefix:@"@"];
}

// {CGPoint="x"d"y"d} -> {CGPoint=dd}
static NSString *FJSTypeByRemovingFieldNames(NSString *runtimeType) {
    
    if ([runtimeType rangeOfString:@"\""].location == NSNotFound) {
        return runtimeType;
    }
    
    return [runtimeType stringByReplacingOccurrencesOfString:@"\"[^\"]*\"" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, [runtimeType length])];
}

@implementation FJSFFI


+ (instancetype)ffiWithFunction:(FJSValue*)f caller:(nullable FJSValue*)caller arguments:(NSArray*)args runtime:(FJSRuntime*)runtime {
    
    FJSFFI *ffi = [FJSFFI new];
    [ffi setF:f];
    [ffi setCaller:caller];
    [ffi setArgs:args];
    [ffi setRuntime:runtime];
    
    return ffi;
}

- (FJSValue *)argumentValue:(FJSValue *)argument coercedForSymbol:(FJSSymbol *)argSymbol keepingAlive:(NSMutableArray *)coercedArguments {
    
    if ([argument isStruct] && FJSRuntimeTypeIsObject([argSymbol runtimeType])) {
        FJSValue *coercedArgument = [FJSValue valueWithInstance:(__bridge CFTypeRef)[argument structToString] inRuntime:_runtime];
        [coercedArguments addObject:coercedArgument];
        return coercedArgument;
    }
    
    if ([argument isJSNative] && ![argument cValue].type && [[argSymbol runtimeType] hasPrefix:@"{"]) {
        // reasonArgumentsCantBePassed:toSymbol: only lets null and undefined through for structs. Whoever we're calling is going to read a whole struct, so give them an empty one.
        FJSValue *coercedArgument = [FJSValue valueWithEmptyStructForSymbol:argSymbol inRuntime:_runtime];
        [coercedArguments addObject:coercedArgument];
        return coercedArgument;
    }
    
    if ([argSymbol isPrintfFormat] && [[argSymbol runtimeType] hasPrefix:@"@"] && ([argument isJSNative] || [argument isInstance])) {
        NSString *format = [argument toObject];
        if ([format isKindOfClass:[NSString class]] && [format rangeOfString:@"%"].location != NSNotFound) {
            FJSValue *coercedArgument = [FJSValue valueWithInstance:(__bridge CFTypeRef)FJSStringByEscapingFormat(format) inRuntime:_runtime];
            [coercedArguments addObject:coercedArgument];
            return coercedArgument;
        }
    }
    
    // Wrapped strings should work anywhere a JavaScript string does. Otherwise the callee gets a pointer to the NSString as its SEL or char *.
    if ([self canConvertStringArgument:argument forSymbol:argSymbol]) {
        FJSValue *coercedArgument = [FJSValue valueWithString:[argument toObject] inRuntime:_runtime];
        [coercedArgument pushJSValueToNativeType:[argSymbol runtimeType]];
        [coercedArguments addObject:coercedArgument];
        return coercedArgument;
    }
    
    if ([argument isInstance] && ![argument isJSNative] && [[argSymbol runtimeType] isEqualToString:@"B"] && ![self canUnboxArgument:argument forSymbol:argSymbol]) {
        // Objects are true in JavaScript.
        FJSValue *coercedArgument = [FJSValue valueWithNumber:@([argument instance] != nil) unboxedAsSymbol:argSymbol inRuntime:_runtime];
        [coercedArguments addObject:coercedArgument];
        return coercedArgument;
    }
    
    // A wrapped NSNumber headed for a primitive has to be unboxed, otherwise the callee gets the bits of the NSNumber's pointer.
    if ([self canUnboxArgument:argument forSymbol:argSymbol]) {
        FJSValue *coercedArgument = [FJSValue valueWithNumber:[argument instance] unboxedAsSymbol:argSymbol inRuntime:_runtime];
        [coercedArguments addObject:coercedArgument];
        return coercedArgument;
    }
    
    return argument;
}

- (BOOL)canUnboxArgument:(FJSValue *)argument forSymbol:(FJSSymbol *)argSymbol {
    
    if ([[argSymbol runtimeType] length] != 1 || [argument isJSNative] || ![argument isInstance]) {
        return NO;
    }
    
    return FJSTypeEncodingIsNumeric([[argSymbol runtimeType] characterAtIndex:0]) && [[argument instance] isKindOfClass:[NSNumber class]];
}

// Is there something in here which NSInvocation and libffi don't know how to pass around? NSDecimal has bitfields: {?=b8b4b1b1b18[8S]}
// NSMethodSignature gives up on those, and leaves us with a struct that has nothing in it: {?}
static BOOL FJSTypeHasBitfields(NSString *runtimeType) {
    
    if (![runtimeType hasPrefix:@"{"]) {
        return NO;
    }
    
    if ([runtimeType rangeOfString:@"="].location == NSNotFound) {
        return YES;
    }
    
    NSString *withoutNames = FJSTypeByRemovingFieldNames(runtimeType);
    withoutNames = [withoutNames stringByReplacingOccurrencesOfString:@"\\{[^={}]*=" withString:@"{" options:NSRegularExpressionSearch range:NSMakeRange(0, [withoutNames length])];
    return [withoutNames rangeOfString:@"b[0-9]" options:NSRegularExpressionSearch].location != NSNotFound;
}

- (nullable NSString *)reasonMethodCantBeCalled:(FJSSymbol *)methodSymbol onObject:(id)object {
    
    BOOL hasBitfields = FJSTypeHasBitfields([[methodSymbol returnValue] runtimeType]);
    for (FJSSymbol *argSymbol in [methodSymbol arguments]) {
        hasBitfields = hasBitfields || FJSTypeHasBitfields([argSymbol runtimeType]);
    }
    
    if (hasBitfields) {
        return [NSString stringWithFormat:@"%@ uses a struct with bitfields in it, which can't be used from JavaScript.", [methodSymbol name]];
    }
    
    // These look for a nil after the last object, and there isn't a way for us to give them one.
    static NSSet *nilTerminated;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        nilTerminated = [NSSet setWithObjects:@"arrayWithObjects:", @"setWithObjects:", @"orderedSetWithObjects:", @"initWithObjects:", @"dictionaryWithObjectsAndKeys:", @"initWithObjectsAndKeys:", nil];
    });
    
    if ([nilTerminated containsObject:[methodSymbol name]] && ![[_args firstObject] isNull] && ![[_args firstObject] isUndefined]) {
        Class c = [object class];
        if ([c isSubclassOfClass:[NSArray class]] || [c isSubclassOfClass:[NSSet class]] || [c isSubclassOfClass:[NSOrderedSet class]] || [c isSubclassOfClass:[NSDictionary class]]) {
            return [NSString stringWithFormat:@"%@ takes a nil terminated list, which can't be done from JavaScript. Try passing an array or an object to something like arrayWithArray: or dictionaryWithDictionary: instead.", [methodSymbol name]];
        }
    }
    
    return nil;
}

// We can't pass along anything for the specifiers in a format to use, so "50% done" and "%@" need to be left as they are. "%%" is still a single %.
static NSString *FJSStringByEscapingFormat(NSString *format) {
    
    NSMutableString *escaped = [NSMutableString string];
    NSArray<NSString *> *parts = [format componentsSeparatedByString:@"%%"];
    for (NSString *part in parts) {
        if ([escaped length] || part != [parts firstObject]) {
            [escaped appendString:@"%%"];
        }
        [escaped appendString:[part stringByReplacingOccurrencesOfString:@"%" withString:@"%%"]];
    }
    
    return escaped;
}

- (BOOL)canConvertStringArgument:(FJSValue *)argument forSymbol:(FJSSymbol *)argSymbol {
    
    if ([[argSymbol runtimeType] length] != 1 || [argument isJSNative] || ![argument isInstance]) {
        return NO;
    }
    
    char type = [[argSymbol runtimeType] characterAtIndex:0];
    
    return (type == _C_SEL || type == _C_CHARPTR || (FJSTypeEncodingIsNumeric(type) && type != _C_BOOL)) && [[argument instance] isKindOfClass:[NSString class]];
}

// Is this a wrapped object (or class, or block) on its way to something that can't be one? The callee would end up with the bits of our pointer.
- (BOOL)isObjectArgument:(FJSValue *)argument incompatibleWithSymbol:(FJSSymbol *)argSymbol {
    
    if ([argument isJSNative] || !([argument isInstance] || [argument isClass] || [argument isBlock]) || ![[argSymbol runtimeType] length]) {
        return NO;
    }
    
    char type = [[argSymbol runtimeType] characterAtIndex:0];
    
    if (type == _C_BOOL && [argument isInstance]) {
        return NO;
    }
    
    if (type == _C_CLASS) {
        return ![argument isClass];
    }
    
    return type == _C_STRUCT_B || type == _C_SEL || type == _C_CHARPTR || FJSTypeEncodingIsNumeric(type);
}

// ^@, ^d, ^{NSRange=QQ}, ^^{CFError}, and so on. Not ^v or ^{CFString=}, since an object is a fine thing to pass for those.
static BOOL FJSTypeIsPointerToValue(NSString *runtimeType) {
    
    if ([runtimeType length] < 2 || ![runtimeType hasPrefix:@"^"]) {
        return NO;
    }
    
    char type = [runtimeType characterAtIndex:1];
    if (type == _C_STRUCT_B) {
        // NSDecimal comes across as ^{?}, so we don't know how big it is. But it's not something you'd pass an object for.
        return [runtimeType hasPrefix:@"^{?"] || FJSSizeOfType([runtimeType substringFromIndex:1]) > 0;
    }
    
    return type == _C_ID || type == _C_CLASS || type == _C_PTR || FJSTypeEncodingIsNumeric(type);
}

// CoreGraphics doesn't look at what it's given before using it, so CGPathIsEmpty(NSDate.date()) would go off into the weeds.
// This is only for the CG types. The toll-free bridged ones are happy to take a number of different things.
static BOOL FJSIsWrongCGType(id object, FJSSymbol *argSymbol) {
    
    NSString *runtimeType = [argSymbol runtimeType];
    if (!object || ![runtimeType hasPrefix:@"^{CG"]) {
        return NO;
    }
    
    NSString *functionName = [[FJSSymbol symbolForCFType:runtimeType] typeIDFunctionName];
    CFTypeID (*typeIDFunction)(void) = [functionName length] ? (CFTypeID (*)(void))dlsym(RTLD_DEFAULT, [functionName UTF8String]) : NULL;
    
    return typeIDFunction && CFGetTypeID((__bridge CFTypeRef)object) != typeIDFunction();
}

// Whoever we're calling is going to write to the pointer, so there needs to be enough room for it, and an objectPointer() needs to end up with an object.
static NSString *FJSReasonPointerCantBeUsed(FJSPointer *pointer, NSString *runtimeType) {
    
    if ([runtimeType length] < 2 || ![runtimeType hasPrefix:@"^"]) {
        return nil;
    }
    
    NSString *pointeeType = [runtimeType substringFromIndex:1];
    char type = [pointeeType characterAtIndex:0];
    size_t size = FJSSizeOfType(pointeeType);
    
    if (type == _C_STRUCT_B && (![pointer ptrValue] || size > pointer->size)) {
        return [NSString stringWithFormat:@"FJSPointer.pointerWithValue() with the right kind of struct is needed for %@.", runtimeType];
    }
    
    if (size > pointer->size) {
        return [NSString stringWithFormat:@"The FJSPointer is too small for %@.", runtimeType];
    }
    
    if (pointer->cValue.type == _C_ID && (FJSTypeEncodingIsNumeric(type) || type == _C_SEL || type == _C_CHARPTR)) {
        return [NSString stringWithFormat:@"FJSPointer.valuePointer() is needed for %@, not an objectPointer().", runtimeType];
    }
    
    return nil;
}

// This is on top of what checkArgumentsWithSymbol: does. It's separate because objects which implement doFJSFunction:… get to see their arguments no matter what they are.
- (nullable NSString *)reasonArgumentsCantBePassed:(NSArray *)arguments toSymbol:(FJSSymbol *)functionSymbol {
    
    NSUInteger idx = 0;
    for (FJSValue *v in arguments) {
        
        if (idx >= [[functionSymbol arguments] count]) {
            break;
        }
        
        FJSSymbol *argSymbol = [[functionSymbol arguments] objectAtIndex:idx];
        
        if ([v isJSNative] && [[argSymbol runtimeType] hasPrefix:@"{"] && ![v isNull] && ![v isUndefined]) {
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. Got a JavaScript value when %@ was needed.", idx, [argSymbol runtimeType]];
        }
        
        if ([[argSymbol runtimeType] hasPrefix:@"@?"] && ![v isBlock] && ![v isNull] && ![v isUndefined] && !([v isInstance] && ![v isJSNative] && ![v instance])) {
            // Whoever gets this is going to call it.
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. A block was needed.", idx];
        }
        
        if (![v isJSNative] && ([v isInstance] || [v isClass] || [v isBlock]) && FJSIsWrongCGType([v instance], argSymbol)) {
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. Got %@ when %@ was needed.", idx, NSStringFromClass([[v instance] class]), [argSymbol runtimeType]];
        }
        
        if ([[argSymbol runtimeType] hasPrefix:@"^?"] && ![v isNull] && ![v isUndefined] && ([v isJSNative] || [v isInstance] || [v isClass] || [v isBlock] || ![v cValue].type)) {
            // This is going to get called, so it can't be just anything.
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. A pointer to a C function was needed.", idx];
        }
        
        if ([[argSymbol runtimeType] hasPrefix:@"["] && ![v isNull] && ![v isUndefined]) {
            // uuid_t is [16C], which is a pointer to 16 bytes by the time it's an argument.
            FJSPointer *pointer = ![v isJSNative] && [v isInstance] && [[v instance] isKindOfClass:[FJSPointer class]] ? [v instance] : nil;
            size_t size = FJSSizeOfType([argSymbol runtimeType]);
            if (!pointer || !size || size > pointer->size) {
                return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. A FJSPointer with room for %@ was needed.", idx, [argSymbol runtimeType]];
            }
        }
        
        if (![v isJSNative] && [v isInstance] && [[v instance] isKindOfClass:[FJSPointer class]]) {
            NSString *reason = FJSReasonPointerCantBeUsed([v instance], [argSymbol runtimeType]);
            if (reason) {
                return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. %@", idx, reason];
            }
        }
        else if ([[argSymbol runtimeType] length] > 1 && [[argSymbol runtimeType] hasPrefix:@"^"] && FJSTypeEncodingIsNumeric([[argSymbol runtimeType] characterAtIndex:1]) && [v isJSNative] && [v toBOOL]) {
            // Something like [1, 2] for a double *. We used to send along NULL.
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. Got a JavaScript value when a FJSPointer or null was needed for %@.", idx, [argSymbol runtimeType]];
        }
        else if (FJSTypeIsPointerToValue([argSymbol runtimeType]) && ![v isJSNative] && ([v isInstance] || [v isClass] || [v isBlock]) && [v instance]) {
            // Something like an NSError **, which would be written right on top of the object.
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. Got an object (%@) when a FJSPointer was needed for %@.", idx, NSStringFromClass([[v instance] class]), [argSymbol runtimeType]];
        }
        
        if ([self isObjectArgument:v incompatibleWithSymbol:argSymbol] && ![self canConvertStringArgument:v forSymbol:argSymbol] && ![self canUnboxArgument:v forSymbol:argSymbol]) {
            return [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. Got an object (%@) when %@ was needed.", idx, NSStringFromClass([[v instance] class]), [argSymbol runtimeType]];
        }
        
        idx++;
    }
    
    return nil;
}

// Turns JavaScript functions into blocks, for the arguments which need one. Returns nil if there's a function we can't do that for.
- (nullable NSArray *)argumentsWithBlocksForFunctions:(NSArray *)arguments symbol:(FJSSymbol *)functionSymbol onObject:(nullable id)object reason:(NSString **)outReason {
    
    NSMutableArray *newArguments = [NSMutableArray arrayWithCapacity:[arguments count]];
    
    NSUInteger idx = 0;
    for (FJSValue *v in arguments) {
        
        NSString *type = idx < [[functionSymbol arguments] count] ? [[[functionSymbol arguments] objectAtIndex:idx] runtimeType] : nil;
        
        if (![type hasPrefix:@"@?"] || ![v isJSFunction]) {
            [newArguments addObject:v];
            idx++;
            continue;
        }
        
        FJSSymbol *blockSymbol = [functionSymbol blockSymbolForArgumentAtIndex:idx onObject:object];
        if (![blockSymbol returnValue]) {
            *outReason = [NSString stringWithFormat:@"Argument at index %ld needs a block, but a JavaScript function can't be used because the block's types aren't in a bridgesupport file.", idx];
            return nil;
        }
        
        id block = [FJSBlock blockWithFunction:v symbol:blockSymbol inRuntime:_runtime];
        if (!block) {
            *outReason = [NSString stringWithFormat:@"Argument at index %ld needs a block which uses a type that JavaScript functions can't be used with.", idx];
            return nil;
        }
        
        [newArguments addObject:[FJSValue valueWithBlock:(__bridge CFTypeRef)block inRuntime:_runtime]];
        idx++;
    }
    
    return newArguments;
}

- (nullable FJSValue *)convertReturnedValue:(FJSValue *)value toSymbol:(FJSSymbol *)symbol keepingAlive:(NSMutableArray *)coercedArguments reason:(NSString **)outReason {
    
    // This has all of the same problems as passing an argument to something.
    FJSSymbol *functionSymbol = [FJSSymbol new];
    [functionSymbol addArgument:symbol];
    
    NSString *reason   = nil;
    NSError *argsErr   = nil;
    NSArray *arguments = [self argumentsWithBlocksForFunctions:@[value] symbol:functionSymbol onObject:nil reason:&reason];
    
    if (arguments && ![self checkArgumentsWithSymbol:functionSymbol usingArguments:arguments isFJSRuntimeCall:NO error:&argsErr]) {
        reason = [argsErr localizedDescription];
    }
    
    if (!reason) {
        reason = [self reasonArgumentsCantBePassed:arguments toSymbol:functionSymbol];
    }
    
    if (reason) {
        *outReason = [reason stringByReplacingOccurrencesOfString:@"Argument at index 0" withString:@"The value returned from the function"];
        return nil;
    }
    
    value = [arguments firstObject];
    [coercedArguments addObject:value];
    
    if ([value isJSNative] && ![[symbol runtimeType] hasPrefix:@"{"]) {
        [value pushJSValueToNativeType:[symbol runtimeType]];
    }
    
    return [self argumentValue:value coercedForSymbol:symbol keepingAlive:coercedArguments];
}

// Methods like contentsOfDirectoryAtPath:error: hand back autoreleased objects. The script might not look at it till later.
- (void)retainObjectsReturnedInArguments:(NSArray *)arguments ofSymbol:(FJSSymbol *)functionSymbol {
    
    NSUInteger idx = 0;
    for (FJSValue *v in arguments) {
        
        NSString *type = idx < [[functionSymbol arguments] count] ? [[[functionSymbol arguments] objectAtIndex:idx] runtimeType] : nil;
        idx++;
        
        if ([v isKindOfClass:[FJSValue class]] && ![v isJSNative] && [v isInstance] && [[v instance] isKindOfClass:[FJSPointer class]]) {
            [(FJSPointer *)[v instance] retainReturnedObject];
            
            if ([type length] == 2 && [type hasPrefix:@"^"] && FJSTypeEncodingIsNumeric([type characterAtIndex:1])) {
                [(FJSPointer *)[v instance] setReturnedValueType:[type characterAtIndex:1]];
            }
        }
    }
}

- (nullable FJSValue*)objcInvoke {
    
    FJSSymbol *functionSymbol = [_f symbol];
    assert(functionSymbol);
    
    NSString *methodName = [functionSymbol name];
    
    if (![_caller instance]) {
        // var f = foo.bar; f();
        NSString *reason = [NSString stringWithFormat:@"The method %@ was called without an object.", methodName];
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    BOOL isInFJSRuntimeCall = NO;
    NSArray *arguments = _args;
    
    if ([methodName hasSuffix:@"nFJSRuntime:"]) {
        isInFJSRuntimeCall = YES;
        arguments = [_args arrayByAddingObject:_runtime];
    }
    
    NSError *argsErr = nil;
    if (![self checkArgumentsWithSymbol:functionSymbol usingArguments:arguments isFJSRuntimeCall:isInFJSRuntimeCall error:&argsErr]) {
        FMAssert(argsErr);
        NSString *reason = [argsErr localizedDescription];
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    FJSValue *returnFValue = nil;
    
    @try {
        
        SEL selector = NSSelectorFromString(methodName);
        id object    = [_caller instance];
        
        FJSValue *doFJSFunctionReturnValue;
        if (!isInFJSRuntimeCall && [object respondsToSelector:@selector(doFJSFunction:inRuntime:withValues:returning:)] && [object doFJSFunction:_f inRuntime:_runtime withValues:_args returning:&doFJSFunctionReturnValue]) {
            // FIXME: Need to check retain counts here. Note to Gus: How about explaining this a bit more in the future?
            return doFJSFunctionReturnValue ? doFJSFunctionReturnValue : [FJSValue valueWithUndefinedInRuntime:_runtime];
        }
        
        NSMethodSignature *methodSignature = [object methodSignatureForSelector:selector];
        if (!methodSignature) {
            // The method was looked up on one object, and then called on another.
            NSString *reason = [NSString stringWithFormat:@"%@ does not have a method named %@.", NSStringFromClass([object class]), methodName];
            [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
            return [FJSValue valueWithUndefinedInRuntime:_runtime];
        }
        
        NSString *cantCallReason = [self reasonMethodCantBeCalled:functionSymbol onObject:object];
        if (cantCallReason) {
            [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:cantCallReason userInfo:nil]];
            return [FJSValue valueWithUndefinedInRuntime:_runtime];
        }
        
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:methodSignature];
        
        
        BOOL hasOutputBuffer = NO;
        for (NSUInteger idx = 0; idx < [arguments count] && !isInFJSRuntimeCall && idx + 2 < [methodSignature numberOfArguments]; idx++) {
            
            const char *type = [methodSignature getArgumentTypeAtIndex:idx + 2];
            if (type[0] == _C_ARY_B) {
                // setArgument:atIndex: takes the whole app down for these, no matter what it's given.
                NSString *reason = [NSString stringWithFormat:@"%@ can't be called, because argument %ld is an array (%s).", methodName, idx, type];
                [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
                return [FJSValue valueWithUndefinedInRuntime:_runtime];
            }
            
            FJSValue *v = [arguments objectAtIndex:idx];
            if (FJSTypeIsCharPointerOrArray([NSString stringWithUTF8String:type]) && ![v isJSNative] && [v isInstance] && [[v instance] isKindOfClass:[FJSPointer class]]) {
                hasOutputBuffer = YES;
            }
        }
        
        // retainArguments makes a copy of any char *, which is only as big as the string that's already in there. That's no good if it's a buffer which is about to be written to, like the uuid_t for getUUIDBytes:.
        // The FJSValues are holding on to everything while the call is made anyway.
        if (!hasOutputBuffer) {
            [invocation retainArguments];
        }
        [invocation setTarget:object];
        [invocation setSelector:selector];
        
        NSUInteger methodArgumentCount = [methodSignature numberOfArguments] - 2;
        if (methodArgumentCount != [arguments count]) {
            
            NSString *reason = [NSString stringWithFormat:@"ObjC method %@ requires %lu %@, but JavaScript passed %zd %@", NSStringFromSelector(selector), methodArgumentCount, (methodArgumentCount == 1 ? @"argument" : @"arguments"), [_args count], ([_args count] == 1 ? @"argument" : @"arguments")];
            
            [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
            
            return [FJSValue valueWithUndefinedInRuntime:_runtime];
        }
        
        NSString *badArgumentReason = nil;
        if (!isInFJSRuntimeCall) {
            arguments = [self argumentsWithBlocksForFunctions:arguments symbol:functionSymbol onObject:object reason:&badArgumentReason];
            badArgumentReason = badArgumentReason ? badArgumentReason : [self reasonArgumentsCantBePassed:arguments toSymbol:functionSymbol];
        }
        
        if (badArgumentReason) {
            [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:badArgumentReason userInfo:nil]];
            return [FJSValue valueWithUndefinedInRuntime:_runtime];
        }
        
        NSMutableArray *coercedArguments = [NSMutableArray array];
        NSInteger currentArgIndex = 0;
        for (FJSValue *v in arguments) {
            NSInteger objcIndex = currentArgIndex + 2;
            
            if (isInFJSRuntimeCall) {
                [invocation setArgument:(void*)&v atIndex:objcIndex];
            }
            else {
                FJSSymbol *argSymbol = [[functionSymbol arguments] objectAtIndex:currentArgIndex];
                FMAssert([argSymbol runtimeType]);
                
                if ([v isJSNative] && ![[argSymbol runtimeType] hasPrefix:@"{"]) {
                    [v pushJSValueToNativeType:[argSymbol runtimeType]];
                }
                
                FJSValue *argumentValue = [self argumentValue:v coercedForSymbol:argSymbol keepingAlive:coercedArguments];
                void *arg = [argumentValue objectStorageForSymbol:argSymbol];
                
                [invocation setArgument:arg atIndex:objcIndex];
            }
            
            currentArgIndex++;
        }
        
        // Invoke
        @try {
            [invocation invoke];
            [self retainObjectsReturnedInArguments:arguments ofSymbol:functionSymbol];
        }
        @catch (NSException *exception) {
            [_runtime reportNSException:exception];
        }
        
        const char *returnType = [methodSignature methodReturnType];
        
        // Check the length and not just for @encode(void), since "oneway void" methods (such as -[NSPasteboard releaseGlobally]) are encoded as "Vv".
        if ([methodSignature methodReturnLength] == 0) {
            returnFValue = [FJSValue valueWithUndefinedInRuntime:_runtime];
        }
        else if (FJSCharEquals(returnType, @encode(Class))) {
            Class c = nil;
            [invocation getReturnValue:&c];
            
            returnFValue = c ? [FJSValue valueWithClass:c inRuntime:_runtime] : [FJSValue valueWithNullInRuntime:_runtime];
        }
        // id
        else if (returnType[0] == _C_ID || // Check the prefix, because blocks are encoded as "@?".
                 [FJSSymbol symbolForCFType:[NSString stringWithUTF8String:returnType]])
        {
            
            // Using CFTypeRef with libffi is a great way to workaround ARC getting in the way of things.
            CFTypeRef cfobject = nil;
            [invocation getReturnValue:&cfobject];
            
            if (cfobject && object_isClass((__bridge id)cfobject)) {
                // An id-typed method can hand back a Class (say, objectAtIndex: on an array of classes). Classes aren't retained or released.
                returnFValue = [FJSValue valueWithClass:(__bridge Class)cfobject inRuntime:_runtime];
            }
            else {
                // This hands back cfobject itself if it's already an FJSValue, which is what the inFJSRuntime: methods return.
                returnFValue = [FJSValue valueWithInstance:cfobject inRuntime:_runtime];
            }
            
            // An init/new/copy method returning an ObjC object hands us a +1 nobody in JS can release, so consume it here.
            // A CF type returned from a new…/create… method is different: by convention (matching C Create functions), the
            // script owns that +1 and releases it with CGImageRelease & co. Our own retain above stays balanced by dealloc.
            BOOL returnsObjCObject = returnType[0] == _C_ID;
            if (cfobject && returnsObjCObject && !object_isClass((__bridge id)cfobject) && [functionSymbol returnsRetained]) {
                // FJSTrace(@"objcInvoke Releasing %@", cfobject);
                // We're already +2 on the object now. Time to bring it back down with CFRelease
                CFRelease(cfobject);
            }
            
        }
        else  {
            
            
            if ([functionSymbol returnValue]) {
                returnFValue = [FJSValue valueWithSymbol:[functionSymbol returnValue] inRuntime:_runtime];
                [invocation getReturnValue:[returnFValue objectStorage]];
            }
        }
    }
    @catch (NSException *e) {
        [_runtime reportNSException:e];
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    
    //FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    //FJSTrace(@"returning %@", returnFValue);
    
    return returnFValue ? returnFValue : [FJSValue valueWithNullInRuntime:_runtime];
}

- (BOOL)checkArgumentsWithSymbol:(FJSSymbol*)functionSymbol usingArguments:(NSArray*)args isFJSRuntimeCall:(BOOL)isFJSRuntimeCall error:(NSError **)outError {
    
    size_t functionArgumentCount = [[functionSymbol arguments] count];
    if ([functionSymbol arguments] && ([args count] != functionArgumentCount)) {
        // The runtime gets added to the end of the arguments for inFJSRuntime: methods, but the script doesn't know about that.
        size_t neededCount = isFJSRuntimeCall && functionArgumentCount ? functionArgumentCount - 1 : functionArgumentCount;
        size_t passedCount = isFJSRuntimeCall && [args count] ? [args count] - 1 : [args count];
        NSString *reason = [NSString stringWithFormat:@"Method %@ requires %zu %@, but JavaScript passed %zu %@", [functionSymbol name], neededCount, (neededCount == 1 ? @"argument" : @"arguments"), passedCount, (passedCount == 1 ? @"argument" : @"arguments")];
        
        if (outError) {
            *outError = [NSError errorWithDomain:FMJavaScriptExceptionName code:1 userInfo:@{NSLocalizedDescriptionKey : reason}];
        }
        
        return NO;
    }
    
    if ([[functionSymbol name] isEqualToString:@"pointerWithValue:inFJSRuntime:"] && [_caller isClass] && [_caller rtClass] == [FJSPointer class]) {
        // Short circut.
        return YES;
    }
    
    NSUInteger idx = 0;
    for (FJSValue *v in args) {
        
        if (isFJSRuntimeCall && idx == ([args count] - 1)) {
            FMAssert([v isKindOfClass:[FJSRuntime class]]);
            break;
        }
        
        FJSSymbol *argSym = [[functionSymbol arguments] objectAtIndex:idx];
        FJSSymbol *jsSymbol = [v symbol];
        
        if ([v isJSNative]) {
        
        }
        else if ([v isClass] && ([[argSym runtimeType] isEqualToString:@"#"] || FJSRuntimeTypeIsObject([argSym runtimeType]))) {
            // A Class value's symbol is the class symbol from bridgesupport, which has no runtime type. Classes are objects too, so let them through for @ as well.
        }
        else if ([self canUnboxArgument:v forSymbol:argSym]) {
            // We'll turn this into the right kind of number when the arguments are built.
        }
        else if ([self canConvertStringArgument:v forSymbol:argSym]) {
            // Same with this one.
        }
        else if ([v isInstance] && [[argSym runtimeType] isEqualToString:@"B"]) {
            // And this one.
        }
        else if ([v isBlock] && FJSRuntimeTypeIsObject([argSym runtimeType])) {
            // Blocks get a symbol without a runtime type once they've been called.
        }
        else if (jsSymbol) {
            
            NSString *symbolRTType = [jsSymbol runtimeType];
            
            if (![[argSym runtimeType] isEqualToString:symbolRTType]) {
                
                BOOL looksReasonable = (FJSRuntimeTypeIsObject([argSym runtimeType]) && ([symbolRTType hasPrefix:@"^{C"] || [symbolRTType hasPrefix:@"{"]));
                if (!looksReasonable && ([[argSym runtimeType] hasPrefix:@"{?="] || [symbolRTType hasPrefix:@"{?="])) {
                    // We only know the name of one of these ({NSOperatingSystemVersion=qqq} and {?=qqq}), so go by what's in them.
                    NSRange argFields = [[argSym runtimeType] rangeOfString:@"="];
                    NSRange symbolFields = [symbolRTType rangeOfString:@"="];
                    if ([[argSym runtimeType] hasPrefix:@"{"] && [symbolRTType hasPrefix:@"{"] && argFields.location != NSNotFound && symbolFields.location != NSNotFound) {
                        looksReasonable = [[[argSym runtimeType] substringFromIndex:argFields.location] isEqualToString:[symbolRTType substringFromIndex:symbolFields.location]];
                    }
                }
                
                if (!looksReasonable && [symbolRTType hasPrefix:@"{"]) {
                    // Structs from inside another struct (rect.size) have the names of the fields in their type.
                    // got {CGSize="width"d"height"d} when {CGSize=dd} was needed.
                    looksReasonable = [[argSym runtimeType] isEqualToString:FJSTypeByRemovingFieldNames(symbolRTType)];
                }
                
                
                if (!looksReasonable) {
                    
                    debug(@"Bad argument at index %ld", idx);
                    NSString *reason = [NSString stringWithFormat:@"Argument at index %ld is of the wrong type. Got %@ when %@ was needed.", idx, [jsSymbol runtimeType], [argSym runtimeType]];
                    
                    if (outError) {
                        *outError = [NSError errorWithDomain:FMJavaScriptExceptionName code:2 userInfo:@{NSLocalizedDescriptionKey : reason}];
                    }
                    
                    return NO;
                }
            }
            
        }
        
        idx++;
    }
    
    return YES;
}


- (nullable FJSValue*)callFunction {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    FMAssert(_f);
    FMAssert([_f isCFunction] || [_f isClassMethod] || [_f isInstanceMethod] || [_f isBlock] || [_f isJSFunction]);
    
    if ([_f isJSFunction]) {
        debug(@"Well shit… %p", (__bridge void *)_f);
        
        return nil;
        
        FMAssert(NO);
        
        JSValueRef *jsArgumentsArray = nil;
        NSUInteger argumentsCount = [_args count];
        if (argumentsCount) {
            jsArgumentsArray = calloc(argumentsCount, sizeof(JSValueRef));
            
            for (NSUInteger i = 0; i < argumentsCount; i++) {
                FJSValue *argument = [_args objectAtIndex:i];
                FMAssert([argument isKindOfClass:[FJSValue class]]);
                
                jsArgumentsArray[i] = [argument nativeJSValueRef];
            }
        }
        
        JSObjectRef jsFunction = [_f JSObjectRef];
        JSValueRef exception = NULL;
        JSValueRef jsFunctionReturnValue = JSObjectCallAsFunction([_runtime contextRef], jsFunction, NULL, argumentsCount, jsArgumentsArray, &exception);
        
        if (jsArgumentsArray) {
            free(jsArgumentsArray);
        }
        
        FJSValue *returnValue = nil;
        
        if (exception) {
            [_runtime reportPossibleJSException:exception];
        }
        else {
            returnValue = [FJSValue valueWithJSValueRef:(JSObjectRef)jsFunctionReturnValue inRuntime:_runtime];
        }
        
        
        return returnValue;
    }
    
    
    if ([_f isClassMethod] || [_f isInstanceMethod]) {
        return [self objcInvoke];
    }
    
    void *callAddress = nil;
    FJSSymbol *functionSymbol = nil;
    
    if ([_f isBlock]) {
        
        callAddress = FJSCallAddressForBlock([_f instance]);
        
        functionSymbol = [_f symbol];
        if (!functionSymbol) {
            const char *typeEncoding = FJSTypeEncodingForBlock([_f instance]);
            functionSymbol = [FJSSymbol symbolForBlockTypeEncoding:typeEncoding];
            [_f setSymbol:functionSymbol];
        }
        
        
        FMAssert(callAddress);
        FMAssert(functionSymbol);
    }
    else {
        
        functionSymbol = [_f symbol];
        FMAssert(functionSymbol);
        NSString *functionSymbolName = [functionSymbol name];
        
        if ([functionSymbolName UTF8String]) {
            callAddress = dlsym(RTLD_DEFAULT, [functionSymbolName UTF8String]);
        }
        else {
            NSLog(@"Could not find function symbol name for %@", _f);
            return nil;
        }
    }
    
    if (![functionSymbol arguments] && [_args count]) {
        // checkArgumentsWithSymbol: doesn't know the difference between no arguments, and not knowing about the arguments.
        NSString *reason = [NSString stringWithFormat:@"%@ doesn't take any arguments, but JavaScript passed %lu", [_f isBlock] ? @"The block" : [functionSymbol name], (unsigned long)[_args count]];
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    NSError *argsErr = nil;
    if (![self checkArgumentsWithSymbol:functionSymbol usingArguments:_args isFJSRuntimeCall:NO error:&argsErr]) {
        
        FMAssert(argsErr);
        
        NSString *reason = [argsErr localizedDescription];
        FMAssert(reason);
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    

    NSString *badArgumentReason = nil;
    NSArray *arguments = [self argumentsWithBlocksForFunctions:_args symbol:functionSymbol onObject:nil reason:&badArgumentReason];
    badArgumentReason = badArgumentReason ? badArgumentReason : [self reasonArgumentsCantBePassed:arguments toSymbol:functionSymbol];
    if (badArgumentReason) {
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:badArgumentReason userInfo:nil]];
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    if (!callAddress) {
        // It's in the bridgesupport file, but not on this version of the OS.
        NSString *reason = [NSString stringWithFormat:@"Can't find the function %@", [functionSymbol name]];
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    FMAssert(_runtime);
    
    // Prepare ffi
    ffi_cif cif;
    ffi_type** ffiArgs = NULL;
    void** ffiValues = NULL;
    
    
    
    // Build the arguments
    unsigned int ffiArgumentCount = (unsigned int)[_args count];

    if ([_f isBlock]) {
        ffiArgumentCount++;
    }
    
    NSMutableArray *coercedArguments = [NSMutableArray array];
    
    if (ffiArgumentCount > 0) {
        ffiArgs = malloc(sizeof(ffi_type *) * ffiArgumentCount);
        ffiValues = malloc(sizeof(void *) * ffiArgumentCount);
        NSInteger ffiArgIndex = 0;
        if ([_f isBlock]) {
            ffiArgs[ffiArgIndex]   = &ffi_type_pointer;
            ffiValues[ffiArgIndex] = [_f objectStorage];
            ffiArgIndex++;
        }
        
        for (NSInteger symbolArgIndex = 0; ffiArgIndex < ffiArgumentCount; ffiArgIndex++, symbolArgIndex++) {
            FJSValue *arg     = [arguments objectAtIndex:symbolArgIndex];
            FJSSymbol *argSym = [[[_f symbol] arguments] objectAtIndex:symbolArgIndex];
            assert(argSym);
            
            if ([arg isJSNative] && ![[argSym runtimeType] hasPrefix:@"{"]) {
                // Convert this to the argSymTupe?
                [arg pushJSValueToNativeType:[argSym runtimeType]];
                [arg setSymbol:argSym];
            }
            else if (!([arg isInstance] || [arg isClass] || [arg isBlock]) && [[argSym runtimeType] hasPrefix:@"@"]) {
                
                if ([[argSym runtimeType] isEqualToString:@"^"]) {
                    // This is probably a CFTypeRef, but how do we check?
                }
                
                //FMAssert(NO);
            }
            
            FJSValue *argumentValue = [self argumentValue:arg coercedForSymbol:argSym keepingAlive:coercedArguments];
            // Go by the argument's type for structs, since the value's type can have field names in it.
            ffi_type *type         = [argumentValue isStruct] ? [FJSFFI ffiTypeForStructure:[argSym runtimeType]] : [argumentValue FFITypeWithHint:[argSym runtimeType]];
            ffiArgs[ffiArgIndex]   = type;
            ffiValues[ffiArgIndex] = [argumentValue objectStorageForSymbol:argSym];
            //[FJSFFI describeFFIType:type];
        }
    }
    
    FJSValue *returnValue = [functionSymbol returnValue] ? [FJSValue valueWithSymbol:[functionSymbol returnValue] inRuntime:_runtime] : nil;
    
    ffi_type *returnType = returnValue ? [returnValue FFIType] : &ffi_type_void;
    
    BOOL knowsAllTypes = returnType != NULL;
    for (unsigned int idx = 0; idx < ffiArgumentCount; idx++) {
        knowsAllTypes = knowsAllTypes && ffiArgs[idx];
    }
    
    ffi_status prep_status = knowsAllTypes ? ffi_prep_cif(&cif, FFI_DEFAULT_ABI, ffiArgumentCount, returnType, ffiArgs) : FFI_BAD_TYPEDEF;
    
    // Call
    if (prep_status == FFI_OK) {
        void *returnStorage = [returnValue objectStorage];
        
        @try {
            ffi_call(&cif, (void(*)(void))callAddress, returnStorage, ffiValues);
            [self retainObjectsReturnedInArguments:_args ofSymbol:functionSymbol];
            
            returnValue = [returnValue valueByRetainingReturnedObject];
        }
        @catch (NSException *e) {
            [_runtime reportNSException:e];
            [returnValue forgetReturnedValue];
            returnValue = nil;
        }
        
        //[FJSFFI describeFFIType:returnType];
    }
    else {
        NSString *reason = [NSString stringWithFormat:@"%@ uses a type which can't be used from JavaScript.", [_f isBlock] ? @"The block" : [functionSymbol name]];
        [_runtime reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:reason userInfo:nil]];
        [returnValue forgetReturnedValue];
        returnValue = [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
    if (ffiArgumentCount > 0) {
        free(ffiArgs);
        free(ffiValues);
    }
    
    if (returnType == &ffi_type_void) {
        return [FJSValue valueWithUndefinedInRuntime:_runtime];
    }
    
#ifdef DEBUG
    if ([[[_f symbol] name] isEqualToString:@"CGImageSourceCreateThumbnailAtIndex"]) {
        FMAssert([returnValue isCFType]);
    }
#endif
    
    
    //debug(@"[returnValue isInstance]: %ld", [returnValue isInstance]);
    //debug(@"[returnValue instance]: %ld", [returnValue instance]);
    
    BOOL isNullInstance = ([returnValue isInstance] && ![returnValue instance]);
    BOOL isNullCFType   = ([returnValue isCFType]   && ![returnValue CFTypeRef]);
    
    if (isNullInstance || isNullCFType) {
        return [FJSValue valueWithNullInRuntime:_runtime];
    }
    
    return returnValue ? returnValue : [FJSValue valueWithNullInRuntime:_runtime];
}

+ (ffi_type *)ffiTypeAddressForTypeEncoding:(char)encoding {
    switch (encoding) {
        case _C_ID:
        case _C_CLASS:
        case _C_SEL:
        case _C_PTR:
        case _C_CHARPTR:    return &ffi_type_pointer;
        case _C_CHR:        return &ffi_type_sint8;
        case _C_UCHR:       return &ffi_type_uint8;
        case _C_SHT:        return &ffi_type_sint16;
        case _C_USHT:       return &ffi_type_uint16;
        case _C_INT:
        case _C_LNG:        return &ffi_type_sint32;
        case _C_UINT:
        case _C_ULNG:       return &ffi_type_uint32;
        case _C_LNG_LNG:    return &ffi_type_sint64;
        case _C_ULNG_LNG:   return &ffi_type_uint64;
        case _C_FLT:        return &ffi_type_float;
        case _C_DBL:        return &ffi_type_double;
        case _C_BOOL:       return &ffi_type_sint8;
        case _C_VOID:       return &ffi_type_void;
        case _C_CONST:      return &ffi_type_pointer; // FIXME: is this right?
    }
    
    // FFI_TYPE_STRUCT
    
    FMAssert(NO);
    
    return nil;
}

// Moves past whatever is in between a pair of brackets, including the brackets.
static const char *FJSSkipBrackets(const char *s, char open, char close) {
    
    int depth = 0;
    for (; *s; s++) {
        if (*s == open) {
            depth++;
        }
        else if (*s == close && --depth == 0) {
            return s + 1;
        }
    }
    
    return s;
}

// Moves past a single type. We don't care what's on the other end of a pointer, just where it stops.
static const char *FJSSkipType(const char *s) {
    
    while (*s && strchr("^rnNoORVA", *s)) {
        s++;
    }
    
    switch (*s) {
        case '\0':          return s;
        case _C_STRUCT_B:   return FJSSkipBrackets(s, _C_STRUCT_B, _C_STRUCT_E);
        case _C_UNION_B:    return FJSSkipBrackets(s, _C_UNION_B, _C_UNION_E);
        case _C_ARY_B:      return FJSSkipBrackets(s, _C_ARY_B, _C_ARY_E);
        case _C_ID: {
            s++;
            if (*s == '?') { // A block.
                return s + 1;
            }
            
            // This could be the name of the class (@"NSString"), or the name of the next field. A type always comes after a field's name.
            const char *end = *s == '"' ? strchr(s + 1, '"') : NULL;
            if (end && (end[1] == '"' || end[1] == _C_STRUCT_E)) {
                return end + 1;
            }
            return s;
        }
        case _C_BFLD: {
            s++;
            while (isdigit(*s)) {
                s++;
            }
            return s;
        }
    }
    
    return s + 1;
}

// Returns the types of the fields, with arrays for the structs in a struct. Returns nil if there's something in it that libffi can't deal with.
+ (nullable NSArray *)ffiElementsForStructEncoding:(const char *)s end:(const char **)outEnd {
    
    // {CGRect={CGPoint=dd}{CGSize=dd}}
    // {_NSRange=QQ}
    // {NSHashTableCallBacks=^?^?^?^?^?}
    
    const char *end = FJSSkipBrackets(s, _C_STRUCT_B, _C_STRUCT_E);
    if (outEnd) {
        *outEnd = end;
    }
    
    while (s < end && *s != '=') { // Move past the name.
        s++;
    }
    
    NSMutableArray *elements = [NSMutableArray array];
    
    if (s < end) {
        s++;
    }
    
    while (s < end && *s != _C_STRUCT_E) {
        
        if (*s == '"') { // The name of a field.
            const char *nameEnd = strchr(s + 1, '"');
            if (!nameEnd) {
                return nil;
            }
            s = nameEnd + 1;
            continue;
        }
        
        if (strchr("rnNoORVA", *s)) {
            s++;
            continue;
        }
        
        if (*s == _C_STRUCT_B) { // structs in structs!
            NSArray *nested = [self ffiElementsForStructEncoding:s end:&s];
            if (!nested) {
                return nil;
            }
            [elements addObject:nested];
            continue;
        }
        
        if (*s == _C_ARY_B) { // [8S]. libffi doesn't have arrays, but it's the same thing as having that many fields.
            
            const char *arrayEnd = FJSSkipBrackets(s, _C_ARY_B, _C_ARY_E);
            char *type = NULL;
            unsigned long count = strtoul(s + 1, &type, 10);
            
            NSString *single = [[NSString alloc] initWithBytes:type length:(arrayEnd - type) encoding:NSUTF8StringEncoding];
            single = [NSString stringWithFormat:@"{?=%@}", [single hasSuffix:@"]"] ? [single substringToIndex:[single length] - 1] : single];
            
            NSArray *arrayElements = count <= 1024 ? [self ffiElementsForStructEncoding:[single UTF8String] end:NULL] : nil;
            if (!arrayElements) {
                return nil;
            }
            
            for (unsigned long idx = 0; idx < count; idx++) {
                [elements addObjectsFromArray:arrayElements];
            }
            
            s = arrayEnd;
            continue;
        }
        
        if (*s != _C_PTR && !strchr("@#:*", *s) && !FJSTypeEncodingIsNumeric(*s)) { // Unions, bitfields, long doubles.
            return nil;
        }
        
        [elements addObject:[NSString stringWithFormat:@"%c", *s]];
        s = FJSSkipType(s);
    }
    
    return [elements count] ? elements : nil;
}

+ (ffi_type *)ffiTypeForArrayEncoding:(NSArray*)encodings {
    
    
    ffi_type *struct_type = calloc(sizeof(ffi_type), 1);
    
    // Build FFI type
    struct_type->size      = 0;
    struct_type->alignment = 0;
    struct_type->type      = FFI_TYPE_STRUCT;
    struct_type->elements  = calloc(sizeof(ffi_type *), [encodings count] + 1);
    
    size_t idx = 0;
    for (id type in encodings) {
        
        ffi_type *elementType;
        
        if ([type isKindOfClass:[NSArray class]]) {
            elementType = [self ffiTypeForArrayEncoding:type];
        }
        else {
            FMAssert([type isKindOfClass:[NSString class]]);
            elementType = [self ffiTypeAddressForTypeEncoding:[type characterAtIndex:0]];
        }
        
        FMAssert(elementType);
        
        struct_type->elements[idx] = elementType;
        
        idx++;
    }
    
    FMAssert(idx == [encodings count]);
    struct_type->elements[idx] = nil;
    
    return struct_type;
}

+ (nullable ffi_type *)ffiTypeForStructure:(NSString*)structEncoding {
    
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        FJSFFIStructureLookup = [NSMutableDictionary dictionary];
    });
    
    @synchronized (self) {
        NSValue *v = [FJSFFIStructureLookup objectForKey:structEncoding];
        if (v) {
            return [v pointerValue];
        }
    }
    
    FMAssert([structEncoding hasPrefix:@"{"]);
    if (![structEncoding hasPrefix:@"{"]) {
        NSLog(@"Struct '%@' has wrong prefix (needed '{')", structEncoding);
        return nil;
    }
    
    ffi_type *type = nil;
    
    @synchronized (self) {
        
        NSArray *elements = [self ffiElementsForStructEncoding:[structEncoding UTF8String] end:NULL];
        if (!elements) {
            NSLog(@"Can't make a libffi type for %@", structEncoding);
            return nil;
        }
        
        type = [self ffiTypeForArrayEncoding:elements];
        
        [FJSFFIStructureLookup setObject:[NSValue valueWithPointer:type] forKey:structEncoding];
    }
    
    FMAssert(type);
    
    return type;
    
    
}

/* Keep this around. We're caching the ffi_type now, but… well, we might need this again some day?
+ (void)freeFFIStructureType:(ffi_type*)structType {
 
    if (structType->type != FFI_TYPE_STRUCT) {
        NSLog(@"Attempt to free a ffi_type that's not a struct.");
        FMAssert(NO);
        return;
    }
    
    size_t idx = 0;
    ffi_type *curElement = structType->elements[idx];
    while (curElement) {
        
        if (curElement->type == FFI_TYPE_STRUCT) {
            [self freeFFIStructureType:curElement];
        }
        
        idx++;
        curElement = structType->elements[idx];
    }
    
    free(structType);
}
*/

+ (size_t)countOfElementsInType:(ffi_type*)type {
    
    if (!type->elements) {
        return 0;
    }
    
    size_t idx = 0;
    ffi_type *curElement = type->elements[idx];
    while (curElement) {
        idx++;
        curElement = type->elements[idx];
    }
    return idx;
}

+ (NSString*)FFIType:(unsigned short)type {
    
    switch (type) {
        case FFI_TYPE_VOID:
            return @"void";
            
        case FFI_TYPE_INT:
            return @"int";
            
        case FFI_TYPE_FLOAT:
            return @"float";
            
        case FFI_TYPE_DOUBLE:
            return @"double";
#if defined(__i386__) || defined(__x86_64__)
        case FFI_TYPE_LONGDOUBLE:
            return @"long double";
#endif
        case FFI_TYPE_UINT8:
            return @"uint8";
            
        case FFI_TYPE_SINT8:
            return @"sint8";
            
        case FFI_TYPE_UINT16:
            return @"uint16";
            
        case FFI_TYPE_SINT16:
            return @"sint16";
            
        case FFI_TYPE_UINT32:
            return @"uint32";
            
        case FFI_TYPE_SINT32:
            return @"sint32";
            
        case FFI_TYPE_UINT64:
            return @"uint64";
            
        case FFI_TYPE_SINT64:
            return @"sint64";
            
        case FFI_TYPE_STRUCT:
            return @"struct";
            
        case FFI_TYPE_POINTER:
            return @"pointer";
            
        default:
            break;
    }
    
    FMAssert(NO);
    
    return nil;
}

+ (void)describeFFIType:(ffi_type*)type prefix:(NSString*)prefix {
    
    
    printf("%stype:      %s (%d)\n", [prefix UTF8String], [[self FFIType:type->type] UTF8String], type->type);
    //printf("%ssize:      %ld\n", [prefix UTF8String], type->size);
    //printf("%salignment: %d\n", [prefix UTF8String], type->alignment);
    
    if (type->elements) {
        
        printf("%selements:  (%ld)\n", [prefix UTF8String], [self countOfElementsInType:type]);
        size_t idx = 0;
        ffi_type *curElement = type->elements[idx];
        while (curElement) {
            [self describeFFIType:curElement prefix:[prefix stringByAppendingString:@"  "]];
            idx++;
            curElement = type->elements[idx];
        }
    }
    
    
}

+ (void)describeFFIType:(ffi_type*)type {
    
    [self describeFFIType:type prefix:@""];
    
}

@end

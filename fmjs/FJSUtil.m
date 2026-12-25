//
//  FJSUtil.m
//  yd
//
//  Created by August Mueller on 9/13/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import "FJSUtil.h"
#import "FJSFFI.h"
#import "FJS.h"
#import "FJSPrivate.h"

@import ObjectiveC;

BOOL FJSCharEquals(const char *__s1, const char *__s2) {
    return (strcmp(__s1, __s2) == 0);
}

// Release builds use fast math, which lets the compiler assume that there's no such thing as NaN, and isnan() turns into NO. So look at the bits.
BOOL FJSIsNaN(double d) {
    uint64_t bits;
    memcpy(&bits, &d, sizeof(bits));
    return (bits & 0x7FFFFFFFFFFFFFFFULL) > 0x7FF0000000000000ULL;
}

double FJSNaN(void) {
    uint64_t bits = 0x7FF8000000000000ULL;
    double d;
    memcpy(&d, &bits, sizeof(d));
    return d;
}

BOOL FJSStringIsNumber(NSString *ns) {
    
    // return [[NSString stringWithFormat:@"%ld", [s integerValue]] isEqualToString:s];
    // Micro-benchmark says the below is 8x faster than above.
    // What about [ns rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invert]].location == NSNotFound ?
    NSInteger len = [ns length];
    if (len == 0) {
        return NO;
    }
    
    unichar *c = malloc(sizeof(unichar) * len);
    [ns getCharacters:c range:NSMakeRange(0, len)];
    
    BOOL isNumber = YES;
    for (NSInteger i = 0; i < len; i++) {
        if(!isdigit(c[i]) ){
            isNumber = NO;
            break;
        }
    }
    
    free(c);
    
    return isNumber;
}

// An NSException's description is its reason, and a script can put anything it wants in there. JSC will take the app down if it's given something that's not a string.
NSString *FJSDescriptionOfObject(id object) {
    
    id description = [object description];
    if (!description) {
        return @"";
    }
    
    return [description isKindOfClass:[NSString class]] ? description : [NSString stringWithFormat:@"%@", description];
}

// char *, const char *, and things like uuid_t ([16C]). They're all pointers when they're used as an argument, but they aren't encoded with a ^.
BOOL FJSTypeIsCharPointerOrArray(NSString *runtimeType) {
    
    NSString *type = [runtimeType stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"rnNoORV"]];
    return [type hasPrefix:@"*"] || [type hasPrefix:@"["];
}

// How big is one of these in memory? Returns zero if we don't know, or if nobody does ({CGPath=}).
size_t FJSSizeOfType(NSString *runtimeType) {
    
    if (![runtimeType length] || [runtimeType hasPrefix:@"v"]) {
        return 0;
    }
    
    if ([runtimeType hasPrefix:@"{"]) {
        
        NSString *name = [runtimeType rangeOfString:@"="].location != NSNotFound ? FJSStructNameFromRuntimeType(runtimeType) : nil;
        FJSSymbol *structSymbol = name ? [FJSSymbol symbolForName:name] : nil;
        if ([[structSymbol symbolType] isEqualToString:@"struct"] && [structSymbol structSize]) {
            return [structSymbol structSize];
        }
    }
    
    NSUInteger size = 0;
    @try {
        NSGetSizeAndAlignment([runtimeType UTF8String], &size, NULL);
    }
    @catch (NSException *e) {
        size = 0;
    }
    
    return size;
}

NSString *FJSStructNameFromRuntimeType(NSString *runtimeType) {
    
    if (![runtimeType hasPrefix:@"{"]) {
        FMAssert(NO);
        return nil;
    }
    
    NSRange r = [runtimeType rangeOfString:@"="];
    if (r.location == NSNotFound) {
        FMAssert(NO);
        return nil;
    }
    
    if  (r.location < 3) {
        return nil;
    }
    
    
    NSString *l = [runtimeType substringWithRange:NSMakeRange(1, r.location - 1)];
    
    if ([l hasPrefix:@"_"]) {
        l = [l substringFromIndex:1];
    }
    
    return l;
}

// The objects we're in the middle of converting. JS objects can contain themselves (a.b = { c : a }), and without keeping track we'd recurse until the stack ran out.
typedef struct FJSConversionParent {
    JSObjectRef object;
    const struct FJSConversionParent *parent;
    NSUInteger depth;
} FJSConversionParent;

// Way more than anyone needs, and not so much that we (or whoever calls -description on the result) run out of stack.
#define FJSMaximumConversionDepth 1000

// new Array(4294967295) is fine in JavaScript since nothing is allocated for it, but NSArray traps when it's asked to make room for that many.
#define FJSMaximumConversionLength (1 << 28)

static id FJSNativeObjectFromJSValueWithParent(JSValueRef jsValue, NSString *typeEncoding, JSContextRef context, const FJSConversionParent *parent);

static BOOL FJSIsBeingConverted(JSValueRef jsValue, const FJSConversionParent *parent) {
    
    for (; parent; parent = parent->parent) {
        if (parent->object == jsValue) {
            return YES;
        }
    }
    
    return NO;
}

// A Proxy can throw when it's asked for its keys, but JSObjectCopyPropertyNames doesn't have a way to tell us that. The exception is left
// pending, and then things like JSValueToObject return NULL. Calling anything which takes an exception will hand it over and clear it out.
JSPropertyNameArrayRef FJSCopyPropertyNames(JSContextRef context, JSObjectRef object, JSValueRef *exception) {
    
    JSValueRef pendingException = NULL;
    JSPropertyNameArrayRef names = JSObjectCopyPropertyNames(context, object);
    JSValueToNumber(context, JSValueMakeNumber(context, 0), &pendingException);
    
    if (exception) {
        *exception = pendingException;
    }
    
    return names;
}

static NSArray *FJSNativeArrayFromJSObject(JSObjectRef arrayValue, JSContextRef ctx, const FJSConversionParent *parent) {
    
    FJSConversionParent current = { arrayValue, parent, parent ? parent->depth + 1 : 0 };
    
    JSValueRef exception = NULL;
    JSStringRef lengthJS = JSStringCreateWithUTF8CString("length");
    NSUInteger length = JSValueToNumber(ctx, JSObjectGetProperty(ctx, arrayValue, lengthJS, NULL), &exception);
    JSStringRelease(lengthJS);
    
    if (exception) {
        return nil;
    }
    
    if (length > FJSMaximumConversionLength) {
        NSLog(@"Not converting an array with a length of %lu", (unsigned long)length);
        return nil;
    }
    
    NSMutableArray *array = [NSMutableArray array];
    
    for (NSUInteger i=0; i<length; i++) {
        id obj = nil;
        JSValueRef jsValue = JSObjectGetPropertyAtIndex(ctx, arrayValue, (unsigned int)i, &exception);
        if (exception != NULL) {
            return nil;
        }
        
        if (FJSIsBeingConverted(jsValue, &current)) {
            NSLog(@"Array can not contain itself, or one of its parents (at index %lu)", (unsigned long)i);
        }
        else {
            obj = FJSNativeObjectFromJSValueWithParent(jsValue, @"@", ctx, &current);
        }
        
        if (obj == nil) {
            obj = [NSNull null];
        }
        
        [array addObject:obj];
    }
    
    return [array copy];
}

static NSDictionary *FJSNativeDictionaryFromJSObject(JSObjectRef jsObject, JSContextRef context, const FJSConversionParent *parent) {
    
    FJSConversionParent current = { jsObject, parent, parent ? parent->depth + 1 : 0 };
    JSValueRef exception = NULL;
    JSPropertyNameArrayRef names = FJSCopyPropertyNames(context, jsObject, &exception);
    NSUInteger length = JSPropertyNameArrayGetCount(names);
    
    if (exception != NULL) {
        JSPropertyNameArrayRelease(names);
        return nil;
    }
    
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionaryWithCapacity:length];
    
    for (NSUInteger i=0; i<length; i++) {
        id obj = nil;
        JSStringRef name = JSPropertyNameArrayGetNameAtIndex(names, i);
        NSString *key = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, name));
        JSValueRef jsValue = JSObjectGetProperty(context, jsObject, name, &exception);
        
        if (exception != NULL) {
            JSPropertyNameArrayRelease(names);
            return nil;
        }
        
        if (FJSIsBeingConverted(jsValue, &current)) {
            NSLog(@"Dictionary can not contain itself, or one of its parents (%@)", key);
            continue;
        }
        
        obj = FJSNativeObjectFromJSValueWithParent(jsValue, @"@", context, &current);
        if (obj == nil) {
            obj = [NSNull null];
        }
        
        [dictionary setObject:obj forKey:key];
    }
    
    JSPropertyNameArrayRelease(names);
    
    return [dictionary copy];
}

// Going straight from a negative (or NaN) double to an unsigned integer is undefined in C, and on Apple silicon you get 0. Passing -1 should
// give you NSUIntegerMax, same as it does in C.
static unsigned long long FJSUnsignedFromDouble(double d) {
    
    if (FJSIsNaN(d)) {
        return 0;
    }
    
    return d < 0 ? (unsigned long long)(long long)d : (unsigned long long)d;
}

id FJSNativeObjectFromJSValue(JSValueRef jsValue, NSString *typeEncoding, JSContextRef context) {
    return FJSNativeObjectFromJSValueWithParent(jsValue, typeEncoding, context, NULL);
}

static id FJSNativeObjectFromJSValueWithParent(JSValueRef jsValue, NSString *typeEncoding, JSContextRef context, const FJSConversionParent *parent) {
    
    
    // FIXME: Hey gus add a  || [FJSSymbol symbolForCFType:typeEncoding] and the rest to make that work for getting CGImageRefs out of things.
    // typeEncoding could be '@"NSString"', thanks to blocks!.
    if ([typeEncoding hasPrefix:@"@"] || [typeEncoding hasPrefix:@"^{CF"]) {
        
        if (JSValueIsString(context, jsValue)) {
            JSStringRef resultStringJS = JSValueToStringCopy(context, jsValue, NULL);
            id o = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, resultStringJS));
            JSStringRelease(resultStringJS);
            return o;
        }
        
        
        if (JSValueIsNumber(context, jsValue)) {
            double v = JSValueToNumber(context, jsValue, NULL);
            return @(v);
        }
        
        if (JSValueIsBoolean(context, jsValue)) {
            bool v = JSValueToBoolean(context, jsValue);
            return @(v);
        }
        
        
        if (JSValueIsNull(context, jsValue) || JSValueIsUndefined(context, jsValue) || !JSValueGetType(context, jsValue)) {
            return nil;
        }
        
        
        if (JSValueIsObject(context, jsValue)) {
            
            JSObjectRef jsObject = JSValueToObject(context, jsValue, NULL);
            
            if (!jsObject) {
                return nil;
            }
            
            if (JSObjectGetPrivate(jsObject)) {
                FMAssert([(__bridge FJSValue *)JSObjectGetPrivate(jsObject) isKindOfClass:[FJSValue class]]);
                FJSValue *value = (__bridge FJSValue *)JSObjectGetPrivate(jsObject);
                
                if ([value isInstance]) {
                    return [value toObject];
                }
                
                if ([value isClass]) {
                    return [value rtClass];
                }
                
                if ([value isBlock]) {
                    return [value instance];
                }
            }
            
            
            
            if (parent && parent->depth >= FJSMaximumConversionDepth) {
                NSLog(@"Not converting an object which is nested more than %d levels deep", FJSMaximumConversionDepth);
                return nil;
            }
            
            BOOL isFunction = JSObjectIsFunction(context, jsObject);
            
            if (isFunction) {
                
                JSStringRef resultStringJS = JSValueToStringCopy(context, jsValue, NULL);
                if (!resultStringJS) { // Someone gave it a toString which throws.
                    return nil;
                }
                
                NSString *functionString = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, resultStringJS));
                JSStringRelease(resultStringJS);
                return functionString;
            }
            else if (JSValueIsArray(context, jsValue)) {
                return FJSNativeArrayFromJSObject(jsObject, context, parent);
            }
            
            return FJSNativeDictionaryFromJSObject(jsObject, context, parent);
        }
        
        if (JSValueGetType(context, jsValue) == FJSTypeBigInt) {
            JSStringRef resultStringJS = JSValueToStringCopy(context, jsValue, NULL);
            if (!resultStringJS) {
                return nil;
            }
            
            NSString *digits = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, resultStringJS));
            JSStringRelease(resultStringJS);
            return [NSDecimalNumber decimalNumberWithString:digits];
        }
        
        if (JSValueGetType(context, jsValue) == FJSTypeSymbol) {
            return nil; // There isn't anything in Cocoa that matches up with these.
        }

#ifdef DEBUG
        JSType type = JSValueGetType(context, jsValue);
        debug(@"What am I supposed to do with %d?", type);
        FMAssert(NO);
#endif
        
    }
    
    
    
    if ([typeEncoding isEqualToString:@"B"]) {
        bool v = JSValueToBoolean(context, jsValue);
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"s"]) {
        short v = JSValueToNumber(context, jsValue, NULL);
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"S"]) {
        unsigned short v = (unsigned short)FJSUnsignedFromDouble(JSValueToNumber(context, jsValue, NULL));
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"i"]) {
        int v = JSValueToNumber(context, jsValue, NULL);
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"I"]) {
        uint v = (uint)FJSUnsignedFromDouble(JSValueToNumber(context, jsValue, NULL));
        return @(v);
    }
    
    
    if ([typeEncoding isEqualToString:@"l"]) {
        long v = JSValueToNumber(context, jsValue, NULL);
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"L"]) {
        unsigned long v = FJSUnsignedFromDouble(JSValueToNumber(context, jsValue, NULL));
        return @(v);
    }
    
    
    if ([typeEncoding isEqualToString:@"q"]) {
        //FMAssert(JSValueIsNumber(context, jsValue)); // See testStringToNumber
        double d = JSValueToNumber(context, jsValue, NULL);
        
        if (FJSIsNaN(d)) {
            printf("Warning: cast overflow prevented in FJSNativeObjectFromJSValue. Returning 0 for long long\n");
            return @(0);
        }
        
        long long v = d;
        
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"Q"]) {
        unsigned long long v = FJSUnsignedFromDouble(JSValueToNumber(context, jsValue, NULL));
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"f"]) {
        float v = JSValueToNumber(context, jsValue, NULL);
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"d"]) {
        double v = JSValueToNumber(context, jsValue, NULL);
        return @(v);
    }
    
    if ([typeEncoding isEqualToString:@"c"] || [typeEncoding isEqualToString:@"C"]) { // _C_CHR, _C_UCHR
        
        id f = FJSNativeObjectFromJSValue(jsValue, @"@", context);
        if ([f isKindOfClass:[NSString class]] && [f length] && [f UTF8String]) { // UTF8String is NULL for things like '\uD800'.
            char c = [f UTF8String][0];
            NSNumber *n = @(c);
            FMAssert(FJSCharEquals([n objCType], @encode(char)));
            return n;
        }
        else if ([f isKindOfClass:[NSNumber class]]) {
            return f;
        }
        
        return nil;
    }
    
    if ([typeEncoding isEqualToString:@"?"]) { // _C_UNDEF
        return nil;
    }
    
    if ([typeEncoding isEqualToString:@"^@"]) { // Pointer to an object. Possibly a block?
        
    }
    
    
    if ([typeEncoding hasPrefix:@"^{CF"]) { // Pointer to a CF object?
        
        FMAssert(NO);
        
    }
    
    if ([typeEncoding hasPrefix:@"^^{CF"]) { // Pointer to a *CFError object?
        if (JSValueIsNull(context, jsValue) || JSValueIsUndefined(context, jsValue) || !JSValueGetType(context, jsValue)) {
            return nil;
        }
        
        FMAssert(NO);
        
    }
    
    
    if ([typeEncoding hasPrefix:@"^@"]) { // Pointer to a NSObject*  - probably NSError ** object?
        
    }
    debug(@"Not sure what to do with type encoding '%@'", typeEncoding);
    
    //assert(NO);
    
    return nil;
}

JSValueRef FJSNativeObjectToJSValue(id o, JSContextRef context) {
    
    if ([o isKindOfClass:[NSString class]]) {
        
        JSStringRef string = JSStringCreateWithCFString((__bridge CFStringRef)o);
        JSValueRef value = JSValueMakeString(context, string);
        JSStringRelease(string);
        return value;
    }
    
    else if ([o isKindOfClass:[NSNumber class]]) {
        
        // The objCType of @(YES) is a char, so it can't be used to tell a boolean from a number that was made from a char.
        BOOL isBoolean = CFGetTypeID((__bridge CFTypeRef)o) == CFBooleanGetTypeID();
#if !OBJC_BOOL_IS_BOOL
        // BOOL is a char on Intel, and key value coding boxes BOOL properties that way.
        isBoolean = isBoolean || (FJSCharEquals([o objCType], @encode(BOOL)) && ([o charValue] == 0 || [o charValue] == 1));
#endif
        if (isBoolean) {
            return JSValueMakeBoolean(context, [o boolValue]);
        }
        else {
            return JSValueMakeNumber(context, [o doubleValue]);
        }
    }
    else if ([o isKindOfClass:[NSException class]]) {
        
        NSException *e = (id)o;
        JSStringRef string = JSStringCreateWithCFString((__bridge CFStringRef)[NSString stringWithFormat:@"%@ %@", [e name], [e reason]]);
        JSValueRef value = JSValueMakeString(context, string);
        JSStringRelease(string);
        return value;
    }
//    else if ([o isKindOfClass:[NSNull class]]) {
//        return JSValueMakeNull(context);
//    }
    
    return nil;
}


#pragma mark -
#pragma mark Type Encodings Stolen from Mocha

/*
 * __alignOf__ returns 8 for double, but its struct align is 4
 * use dummy structures to get struct alignment, each having a byte as first element
 */
typedef struct { char a; void* b; } struct_C_ID;
typedef struct { char a; char b; } struct_C_CHR;
typedef struct { char a; short b; } struct_C_SHT;
typedef struct { char a; int b; } struct_C_INT;
typedef struct { char a; long b; } struct_C_LNG;
typedef struct { char a; long long b; } struct_C_LNG_LNG;
typedef struct { char a; float b; } struct_C_FLT;
typedef struct { char a; double b; } struct_C_DBL;
typedef struct { char a; BOOL b; } struct_C_BOOL;

BOOL FJSGetAlignmentOfTypeEncoding(size_t * alignmentPtr, char encoding) {
    BOOL success = YES;
    size_t alignment = 0;
    switch (encoding) {
        case _C_ID:         alignment = offsetof(struct_C_ID, b); break;
        case _C_CLASS:      alignment = offsetof(struct_C_ID, b); break;
        case _C_SEL:        alignment = offsetof(struct_C_ID, b); break;
        case _C_CHR:        alignment = offsetof(struct_C_CHR, b); break;
        case _C_UCHR:       alignment = offsetof(struct_C_CHR, b); break;
        case _C_SHT:        alignment = offsetof(struct_C_SHT, b); break;
        case _C_USHT:       alignment = offsetof(struct_C_SHT, b); break;
        case _C_INT:        alignment = offsetof(struct_C_INT, b); break;
        case _C_UINT:       alignment = offsetof(struct_C_INT, b); break;
        case _C_LNG:        alignment = offsetof(struct_C_LNG, b); break;
        case _C_ULNG:       alignment = offsetof(struct_C_LNG, b); break;
        case _C_LNG_LNG:    alignment = offsetof(struct_C_LNG_LNG, b); break;
        case _C_ULNG_LNG:   alignment = offsetof(struct_C_LNG_LNG, b); break;
        case _C_FLT:        alignment = offsetof(struct_C_FLT, b); break;
        case _C_DBL:        alignment = offsetof(struct_C_DBL, b); break;
        case _C_BOOL:       alignment = offsetof(struct_C_BOOL, b); break;
        case _C_PTR:        alignment = offsetof(struct_C_ID, b); break;
        case _C_CHARPTR:    alignment = offsetof(struct_C_ID, b); break;
        default:            success = NO; break;
    }
    if (success && alignmentPtr != NULL) {
        *alignmentPtr = alignment;
    }
    return success;
}

BOOL FJSGetSizeOfTypeEncoding(size_t *sizePtr, char encoding) {
    BOOL success = YES;
    size_t size = 0;
    switch (encoding) {
        case _C_ID:         size = sizeof(id); break;
        case _C_CLASS:      size = sizeof(Class); break;
        case _C_SEL:        size = sizeof(SEL); break;
        case _C_PTR:        size = sizeof(void*); break;
        case _C_CHARPTR:    size = sizeof(char*); break;
        case _C_CHR:        size = sizeof(char); break;
        case _C_UCHR:       size = sizeof(unsigned char); break;
        case _C_SHT:        size = sizeof(short); break;
        case _C_USHT:       size = sizeof(unsigned short); break;
        case _C_INT:        size = sizeof(int); break;
        case _C_LNG:        size = sizeof(long); break;
        case _C_UINT:       size = sizeof(unsigned int); break;
        case _C_ULNG:       size = sizeof(unsigned long); break;
        case _C_LNG_LNG:    size = sizeof(long long); break;
        case _C_ULNG_LNG:   size = sizeof(unsigned long long); break;
        case _C_FLT:        size = sizeof(float); break;
        case _C_DBL:        size = sizeof(double); break;
        case _C_BOOL:       size = sizeof(bool); break;
        case _C_VOID:       size = 0; FMAssert(NO); /*why are we here? What api passes just a void?*/ break;
        default:            success = NO; break;
    }
    if (success && sizePtr != NULL) {
        *sizePtr = size;
    }
    return success;
}

BOOL FJSTypeEncodingIsNumeric(char encoding) {
    switch (encoding) {
        case _C_BOOL:
        case _C_CHR:
        case _C_UCHR:
        case _C_SHT:
        case _C_USHT:
        case _C_INT:
        case _C_UINT:
        case _C_LNG:
        case _C_ULNG:
        case _C_LNG_LNG:
        case _C_ULNG_LNG:
        case _C_FLT:
        case _C_DBL:
            return YES;
    }
    return NO;
}

ffi_type * FJSFFITypeForTypeEncoding(char encoding);
ffi_type * FJSFFITypeForTypeEncoding(char encoding) {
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
    }
    return NULL;
}

NSString *FJSDescriptionOfTypeEncoding(char encoding);
NSString *FJSDescriptionOfTypeEncoding(char encoding) {
    switch (encoding) {
        case _C_ID:         return @"id";
        case _C_CLASS:      return @"Class";
        case _C_SEL:        return @"SEL";
        case _C_PTR:        return @"void*";
        case _C_CHARPTR:    return @"char*";
        case _C_CHR:        return @"char";
        case _C_UCHR:       return @"unsigned char";
        case _C_SHT:        return @"short";
        case _C_USHT:       return @"unsigned short";
        case _C_INT:        return @"int";
        case _C_LNG:        return @"long";
        case _C_UINT:       return @"unsigned int";
        case _C_ULNG:       return @"unsigned long";
        case _C_LNG_LNG:    return @"long long";
        case _C_ULNG_LNG:   return @"unsigned long long";
        case _C_FLT:        return @"float";
        case _C_DBL:        return @"double";
        case _C_BOOL:       return @"bool";
        case _C_VOID:       return @"void";
        case _C_UNDEF:      return @"(unknown)";
    }
    return nil;
}

NSString *FJSDescriptionOfTypeEncodingWithFullEncoding(char typeEncoding, NSString *fullTypeEncoding);
NSString *FJSDescriptionOfTypeEncodingWithFullEncoding(char typeEncoding, NSString *fullTypeEncoding) {
    switch (typeEncoding) {
        case _C_VOID:       return @"void";
        case _C_ID:         return @"id";
        case _C_CLASS:      return @"Class";
        case _C_CHR:        return @"char";
        case _C_UCHR:       return @"unsigned char";
        case _C_SHT:        return @"short";
        case _C_USHT:       return @"unsigned short";
        case _C_INT:        return @"int";
        case _C_UINT:       return @"unsigned int";
        case _C_LNG:        return @"long";
        case _C_ULNG:       return @"unsigned long";
        case _C_LNG_LNG:    return @"long long";
        case _C_ULNG_LNG:   return @"unsigned long long";
        case _C_FLT:        return @"float";
        case _C_DBL:        return @"double";
        case _C_STRUCT_B: {
            return @"struct";
            //FMAssert(NO);
            //return [MOFunctionArgument structureTypeEncodingDescription:fullTypeEncoding];
        }
        case _C_SEL:        return @"selector";
        case _C_CHARPTR:    return @"char*";
        case _C_BOOL:       return @"bool";
        case _C_PTR:        return @"void*";
        case _C_UNDEF:      return @"(unknown)";
    }
    return nil;
}

// Thanks, clang!
struct FJSBlock_descriptor {
    unsigned long reserved;
    unsigned long size;
    void *rest[1];
};

struct FJSBlock_literal {
    void *isa;
    int flags;
    int reserved;
    void *invoke;
    struct FJSBlock_descriptor *descriptor;
};

void *FJSCallAddressForBlock(id block) {
    FMAssert([block isKindOfClass:NSClassFromString(@"NSBlock")]);
    return ((__bridge struct FJSBlock_literal *)block)->invoke;
}

const char *FJSTypeEncodingForBlock(id theBlock) {
    struct FJSBlock_literal *block = (__bridge struct FJSBlock_literal *)theBlock;
    struct FJSBlock_descriptor *descriptor = block->descriptor;
    
    int copyDisposeFlag = 1 << 25;
    int signatureFlag = 1 << 30;
    
    assert(block->flags & signatureFlag);
    
    int index = 0;
    if (block->flags & copyDisposeFlag) {
        index += 2;
    }
    
    return descriptor->rest[index];
}

BOOL FJSInstanceIsBlock(id possibleBlock) {
    return [possibleBlock isKindOfClass:NSClassFromString(@"NSBlock")];
}

NSString *FJSUUID(void) {
    CFUUIDRef uuid = CFUUIDCreate(kCFAllocatorDefault);
    NSString *uuidString = (__bridge_transfer NSString *)CFUUIDCreateString(kCFAllocatorDefault, uuid);
    CFRelease(uuid);
    
    return [uuidString lowercaseString];
}

NSString *FJSNameForJSType(JSType type) {
    
    if (type == kJSTypeUndefined) {
        return @"kJSTypeUndefined";
    }
    else if (type == kJSTypeNull) {
        return @"kJSTypeNull";
    }
    else if (type == kJSTypeBoolean) {
        return @"kJSTypeBoolean";
    }
    else if (type == kJSTypeNumber) {
        return @"kJSTypeNumber";
    }
    else if (type == kJSTypeString) {
        return @"kJSTypeString";
    }
    else if (type == kJSTypeObject) {
        return @"kJSTypeObject";
    }
    
    else if (type == FJSTypeSymbol) {
        return @"kJSTypeSymbol";
    }
    else if (type == FJSTypeBigInt) {
        return @"kJSTypeBigInt";
    }
    
    FMAssert(NO); // What type is this?
    
    return nil;
}


// This was taken from jsc-cli
// FIXME: Add the Apple copyright to FMJS.
static NSString *FJSResolveModuleAsFile(NSString *modulePath) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:modulePath]) {
        return modulePath;
    }
    
    if ([[NSFileManager defaultManager] fileExistsAtPath:[modulePath stringByAppendingPathExtension:@"js"]]) {
        return [modulePath stringByAppendingPathExtension:@"js"];
    }
    
    return nil;
}

static NSString *FJSResolveModuleAsDirectory(NSString *modulePath) {
    
//    if ([[NSFileManager defaultManager] fileExistsAtPath:[modulePath stringByAppendingPathComponent:@"package.json"]]) {
//        NSString *path = [modulePath stringByAppendingString:@"package.json"];
//        NSString *fileContents = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
//        JSContext *tempContext = [[JSContext alloc] init];
//        NSString *script = [NSString stringWithFormat:@"JSON.parse(%@)", fileContents];
//        JSValue *result = [tempContext evaluateScript:script];
//        if (![result[@"main"] isUndefined]) {
//            return resolveModuleAsFile([result[@"main"] toString]);
//        }
//    }
    
    if ([[NSFileManager defaultManager] fileExistsAtPath:[modulePath stringByAppendingPathComponent:@"index.js"]]) {
        return [modulePath stringByAppendingPathComponent:@"index.js"];
    }
    
    return nil;
}

static NSArray *FJSNodeModulePaths(NSString *start)
{
    NSArray *parts = [start pathComponents];
    NSUInteger root = [parts indexOfObject:@"node_modules"];
    if (root == NSNotFound)
        root = 0;
    
    NSUInteger i = [parts count] - 1;
    NSMutableArray *dirs = [[NSMutableArray alloc] init];
    while (i > root) {
        NSString *component = [parts objectAtIndex:i];
        if ([component isEqualToString:@"node_modules"]) {
            i -= 1;
            continue;
        }
        [dirs addObject:[NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(0, i)]]];
        i -= 1;
    }
    
    return dirs;
}


static NSString *FJSResolveAsNodeModule(NSString *moduleName, NSString* start)
{
    NSArray *dirs = FJSNodeModulePaths(start);
    for (NSUInteger i = 0; i < [dirs count]; i++) {
        NSString *dir = [dirs objectAtIndex:i];
        NSString *result = FJSResolveModuleAsFile([NSString stringWithFormat:@"%@/%@", dir, moduleName]);
        if (result)
            return result;
        
        result = FJSResolveModuleAsDirectory([NSString stringWithFormat:@"%@/%@", dir, moduleName]);
        if (result)
            return result;
    }
    return nil;
}

NSString *FJSResolveModuleAtPath(NSString *module, NSString *path) {
    
    NSString *result;
    if ([module hasPrefix:@"./"] || [module hasPrefix:@"/"] || [module hasPrefix:@"../"]) {
        result = FJSResolveModuleAsFile([NSString stringWithFormat:@"%@/%@", path, module]);
        
        if (result) {
            return result;
        }
        
        result = FJSResolveModuleAsDirectory([NSString stringWithFormat:@"%@/%@", path, module]);
        if (result) {
            return result;
        }
    }
    
    return FJSResolveAsNodeModule(module, [path stringByDeletingLastPathComponent]);
}


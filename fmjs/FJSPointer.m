//
//  FJSPointer.m
//  FMJS
//
//  Created by August Mueller on 5/16/19.
//  Copyright © 2019 Flying Meat Inc. All rights reserved.
//

#import "FJSPointer.h"
#import "FJS.h"
#import "FJSPrivate.h"
#import <objc/runtime.h>

@implementation FJSPointer

+ (id)objectPointerInFJSRuntime:(FJSRuntime*)rt {
    
    FJSPointer *p = [FJSPointer new];
    
    p->cValue.type = _C_ID;
    p->ptr = &(p->cValue.value);
    p->size = sizeof(p->cValue.value);
    
    return [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(p) inRuntime:rt];
}

+ (id)valuePointerInFJSRuntime:(FJSRuntime*)rt {
    
    FJSPointer *p = [FJSPointer new];
    
    p->ptr = &(p->cValue.value);
    p->size = sizeof(p->cValue.value);
    
    return [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(p) inRuntime:rt];
}


+ (id)pointerWithValue:(FJSValue*)v inFJSRuntime:(FJSRuntime*)rt {
    
    if ([v isJSNative] || ![v cValue].type) { // Functions and methods don't have a type.
        // There's no C memory behind one of these for us to point to.
        [rt reportNSException:[NSException exceptionWithName:FMJavaScriptExceptionName reason:@"FJSPointer.pointerWithValue() needs a native value, like a struct." userInfo:nil]];
        return [FJSValue valueWithNullInRuntime:rt];
    }
    
    FJSPointer *p = [FJSPointer new];
    
    p->ptr = [v objectStorage];
    p->size = [v isStruct] ? FJSSizeOfType([[v symbol] runtimeType]) : sizeof(p->cValue.value);
    
    [p setPtrValue:v];
    
    return [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(p) inRuntime:rt];
}

+ (instancetype)pointerToMemory:(void *)memory ofType:(char)type {
    
    FMAssert(FJSTypeEncodingIsNumeric(type));
    
    FJSPointer *p = [FJSPointer new];
    
    p->cValue.type = type;
    p->ptr = memory;
    p->size = FJSSizeOfType([NSString stringWithFormat:@"%c", type]);
    
    return p;
}

// Whatever was there last is copied, so a script which hung on to us can still look at it.
- (void)forgetMemory {
    [self readMemory];
    ptr = &cValue.value;
    size = sizeof(cValue.value);
}

- (BOOL)pointsToNumber {
    return FJSTypeEncodingIsNumeric(cValue.type) && ptr && !_ptrValue;
}

- (void)readMemory {
    if ([self pointsToNumber] && ptr != &cValue.value) {
        memcpy(&cValue.value, ptr, size);
    }
}

- (BOOL)hasFJSValueForKeyedSubscript:(NSString *)key inRuntime:(FJSRuntime *)runtime {
    return [key isEqualToString:@"value"] && [self pointsToNumber];
}

- (nullable FJSValue *)FJSValueForKeyedSubscript:(NSString *)key inRuntime:(FJSRuntime *)runtime {
    
    if (![self hasFJSValueForKeyedSubscript:key inRuntime:runtime]) {
        return nil;
    }
    
    [self readMemory];
    return [FJSValue valueWithCValue:cValue inRuntime:runtime];
}

- (BOOL)setFJSValue:(FJSValue *)value forKeyedSubscript:(NSString *)key inRuntime:(FJSRuntime *)runtime {
    
    if (![self hasFJSValueForKeyedSubscript:key inRuntime:runtime]) {
        return NO;
    }
    
    NSNumber *number = nil;
    if (cValue.type == _C_BOOL) {
        number = @([value toBOOL]);
    }
    else if (cValue.type == _C_FLT || cValue.type == _C_DBL) {
        number = @([value toDouble]);
    }
    else {
        number = @([value toLongLong]);
    }
    
    FJSSymbol *symbol = [FJSSymbol new];
    [symbol setRuntimeType:[NSString stringWithFormat:@"%c", cValue.type]];
    cValue = [[FJSValue valueWithNumber:number unboxedAsSymbol:symbol inRuntime:runtime] cValue];
    
    if (ptr != &cValue.value) {
        memcpy(ptr, &cValue.value, size);
    }
    
    return YES;
}

- (void)retainReturnedObject {
    if (cValue.type == _C_ID) {
        [self setReturnedObject:(__bridge id)cValue.value.pointerValue];
    }
}

// valuePointer() doesn't know what it's going to be used for. The method or function it was passed to does.
- (void)setReturnedValueType:(char)type {
    if (cValue.type != _C_ID && ptr == &cValue.value) {
        cValue.type = type;
    }
}

- (long long)toInt {
    
    [self readMemory];
    
    switch (cValue.type) {
        case _C_BOOL:       return cValue.value.boolValue;
        case _C_CHR:        return cValue.value.charValue;
        case _C_UCHR:       return cValue.value.ucharValue;
        case _C_SHT:        return cValue.value.shortValue;
        case _C_USHT:       return cValue.value.ushortValue;
        case _C_INT:        return cValue.value.intValue;
        case _C_UINT:       return cValue.value.uintValue;
        case _C_FLT:        return cValue.value.floatValue;
        case _C_DBL:        return cValue.value.doubleValue;
    }
    
    return cValue.value.longLongValue;
}

- (double)toFloat {
    return [self toDouble];
}

- (double)toDouble {
    
    [self readMemory];
    
    if (cValue.type == _C_FLT) {
        return cValue.value.floatValue;
    }
    
    if (cValue.type == _C_ULNG || cValue.type == _C_ULNG_LNG) {
        return cValue.value.unsignedLongLongValue;
    }
    
    if (cValue.type != _C_DBL && FJSTypeEncodingIsNumeric(cValue.type)) {
        return [self toInt];
    }
    
    return cValue.value.doubleValue;
}


@end


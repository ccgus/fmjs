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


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
    
    return [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(p) inRuntime:rt];
}

+ (id)valuePointerInFJSRuntime:(FJSRuntime*)rt {
    
    FJSPointer *p = [FJSPointer new];
    
    p->ptr = &(p->cValue.value);
    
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
    
    [p setPtrValue:v];
    
    return [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(p) inRuntime:rt];
}

- (void)retainReturnedObject {
    if (cValue.type == _C_ID) {
        [self setReturnedObject:(__bridge id)cValue.value.pointerValue];
    }
}

- (long long)toInt {
    return cValue.value.longLongValue;
}

- (double)toFloat {
    return [self toDouble];
}

- (double)toDouble {
    return cValue.value.doubleValue;
}


@end


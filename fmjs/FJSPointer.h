//
//  FJSPointer.h
//  FMJS
//
//  Created by August Mueller on 5/16/19.
//  Copyright © 2019 Flying Meat Inc. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "FJSValue.h"

@interface FJSPointer : NSObject {
    @public
    FJSObjCValue cValue;
    void *ptr;
    size_t size; // How much memory there is at ptr.
}

@property (strong) FJSValue *ptrValue; // ptr points to memory owned by this, so it has to stick around for as long as we do.
@property (strong) id returnedObject;  // What a method put in us (an NSError, usually). It comes to us autoreleased.

- (void)retainReturnedObject;
- (void)setReturnedValueType:(char)type;
- (long long)toInt;
- (double)toDouble;

@end

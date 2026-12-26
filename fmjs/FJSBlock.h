//
//  FJSBlock.h
//  FMJS
//
//  Copyright © 2026 Flying Meat Inc. All rights reserved.
//

#import <Foundation/Foundation.h>

@class FJSValue;
@class FJSSymbol;
@class FJSRuntime;

NS_ASSUME_NONNULL_BEGIN

// Lets a JavaScript function be used as an Objective-C block. The block owns one of these, which holds on to the function until the block goes away or the runtime is shut down.
@interface FJSBlock : NSObject

// The symbol's arguments and return value are the types for the block, and don't include the block itself. Returns nil if there's a type in there we can't deal with.
+ (nullable id)blockWithFunction:(FJSValue *)function symbol:(FJSSymbol *)symbol inRuntime:(FJSRuntime *)runtime;

// Let go of the function. Calling the block after this does nothing, and returns 0 or nil.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END

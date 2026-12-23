//
//  FJSDispatch.m
//  FMJS
//
//  Created by August Mueller on 2/27/20.
//  Copyright © 2020 Flying Meat Inc. All rights reserved.
//

#import "FJSDispatch.h"
#import "FJS.h"
#import "FJSPrivate.h"

@implementation FJSDispatch


+ (void)syncOnMain:(FJSValue *)function inFJSRuntime:(FJSRuntime*)runtime {
    
    
    FMAssert(function);
    
    if ([function isJSFunction]) {
        
        if ([NSThread isMainThread]) {
            [function callWithArguments:@[]];
        }
        else {
            dispatch_sync(dispatch_get_main_queue(), ^{
                [function callWithArguments:@[]];
            });
        }
    }
    else {
        NSLog(@"syncOnMain passed a non function object: %@", function);
    }
}

+ (void)asyncOnMain:(FJSValue *)function inFJSRuntime:(FJSRuntime*)runtime {
    
    
    FMAssert(function);
    
    if ([function isJSFunction]) {
        
        // Nothing in JavaScript has to be holding on to the function by the time we get around to calling it.
        [function protect];
        dispatch_async(dispatch_get_main_queue(), ^{
            [function callWithArguments:@[]];
            [function unprotect];
        });
        
    }
    else {
        NSLog(@"asyncOnMain passed a non function object: %@", function);
    }
}

+ (void)syncOnBackground:(FJSValue *)function inFJSRuntime:(FJSRuntime*)runtime {
    
    
    FMAssert(function);
    
    if ([function isJSFunction]) {
        // Not dispatch_sync, since that's free to run the block on the current thread (which might be the main one).
        dispatch_group_t group = dispatch_group_create();
        dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [function callWithArguments:@[]];
        });
        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
        
    }
    else {
        NSLog(@"syncOnBackground passed a non function object: %@", function);
    }
}

+ (void)asyncOnBackground:(FJSValue *)function inFJSRuntime:(FJSRuntime*)runtime {
    
    
    FMAssert(function);
    
    if ([function isJSFunction]) {
        [function protect];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [function callWithArguments:@[]];
            [function unprotect];
        });
        
    }
    else {
        NSLog(@"asyncOnMain passed a non function object: %@", function);
    }
}



@end

void FJSDispatchSyncOnMainThread(void (^block)(void)) {
    
    if ([NSThread isMainThread]) {
        block();
    }
    else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
}

void FJSDispatchAsyncOnMainThread(void (^block)(void)) {
    
    if ([NSThread isMainThread]) {
        block();
    }
    else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}



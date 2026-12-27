//
//  FJSSymbol.h
//  fmjs
//
//  Created by August Mueller on 10/19/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import <Foundation/Foundation.h>

@class FJSStructSymbol;


NS_ASSUME_NONNULL_BEGIN

@interface FJSSymbol : NSObject {
    
}

@property (strong) NSString *symbolType;
@property (strong) NSString *name;
@property (nonatomic, strong) NSString *runtimeType;
@property (strong) NSString *runtimeValue;
@property (assign) SEL selector;
@property (strong) NSMutableArray *arguments;
@property (strong) NSMutableArray *classMethods;
@property (strong) NSMutableArray *instanceMethods;
@property (strong) FJSSymbol *returnValue;
@property (strong) NSMutableDictionary<NSNumber*, NSString*> *bridgeStructTypes; // For methods in bridgesupport. Argument index -> struct type, with -1 for the return value.
@property (strong) NSMutableDictionary<NSNumber*, FJSSymbol*> *bridgeBlocks; // For methods in bridgesupport. Argument index -> the types for the block.
@property (strong) FJSSymbol *blockSymbol; // For arguments which are blocks, if we know what the block's arguments are.
@property (strong) NSNumber *formatArgument; // For methods in bridgesupport. The index of the printf style format, if there is one.
@property (assign) BOOL isPrintfFormat; // For arguments.
@property (assign) BOOL isClassMethod;
@property (assign) BOOL isSelectorFirstPart; // The name is only the start of a selector (setObject), and the rest of it comes from the arguments: d.setObject('v', {forKey: 'k'})
@property (assign) BOOL isCFType;
@property (strong) NSString *typeIDFunctionName; // For CF types. CGPathGetTypeID, and so on.
@property (assign) BOOL cfTypeReturnsRetained;

- (void)addArgument:(FJSSymbol*)sym;

- (void)addClassMethod:(FJSSymbol*)sym;
- (void)addInstanceMethod:(FJSSymbol*)sym;

- (nullable FJSSymbol*)classMethodNamed:(NSString*)name;
- (nullable FJSSymbol*)instanceMethodNamed:(NSString*)name;
+ (nullable FJSSymbol*)symbolForName:(NSString*)name;
+ (nullable FJSSymbol*)symbolForName:(NSString*)name inObject:(nullable id)object;

// selectorName is a real selector with arguments (foo:bar:), and not one of the ways a script can spell it. So underscores are left alone. Methods with an inFJSRuntime: shadow still get that one.
+ (nullable FJSSymbol*)symbolForSelectorName:(NSString*)selectorName inObject:(id)object;

// For methods with more than one argument, where the script gives us the rest of the selector when it's called. nil if there aren't any methods on the object which start with name.
+ (nullable FJSSymbol*)symbolForSelectorFirstPart:(NSString*)name inObject:(id)object;

// setObject for one of the above. It's also foo for foo:, since there might be a foo:bar: as well. nil for everything else.
- (nullable NSString*)selectorFirstPart;

+ (nullable FJSSymbol*)symbolForBlockTypeEncoding:(const char*)typeEncoding;
+ (nullable FJSSymbol*)symbolForCFType:(NSString*)cftype;

// The types for a block which is an argument to a function, method, or another block. This is nil if they aren't in bridgesupport or the encoding.
- (nullable FJSSymbol*)blockSymbolForArgumentAtIndex:(NSUInteger)idx onObject:(nullable id)object;

- (BOOL)returnsRetained;
- (BOOL)isPointer;

- (NSString*)structName;
- (NSArray*)structFields;
- (size_t)structSize;
- (size_t)structAlignment;
- (nullable FJSStructSymbol*)structFieldNamed:(NSString*)name;

- (void)unmangleArgs;

@end

@interface FJSStructSymbol : NSObject
@property (assign) size_t size;
@property (assign) size_t alignment;
@property (assign) size_t offset; // From the start of the struct, including any padding.
@property (assign) char type;
@property (strong) NSString *name;
@property (strong) NSString *structName;
@end


NS_ASSUME_NONNULL_END


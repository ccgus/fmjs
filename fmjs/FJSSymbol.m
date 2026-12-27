//
//  FJSSymbol.m
//  fmjs
//
//  Created by August Mueller on 10/19/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import "FJSSymbol.h"
#import "FJSSymbolManager.h"
#import "FJS.h"
#import "FJSUtil.h"
#import "TDConglomerate.h"
#import <objc/runtime.h>


@interface FJSSymbolManager (Private)
@property (strong) NSMutableDictionary *symbols;
@property (strong) NSMutableDictionary *cfTypeToSymbolLUT;
- (void)addSymbol:(FJSSymbol*)symbol;
@end

@interface FJSSymbol ()

@property (strong) NSArray *structSymbols;

@end

@implementation FJSSymbol



- (id)copyWithZone:(NSZone *)zone {
    
    FJSSymbol *sym = [[[self class] allocWithZone:zone] init];
    
    sym->_structSymbols = _structSymbols;
    sym->_symbolType = _symbolType;
    sym->_name = _name;
    sym->_runtimeType = _runtimeType;
    sym->_runtimeValue = _runtimeValue;
    sym->_selector = _selector;
    sym->_arguments = _arguments;
    sym->_classMethods = _classMethods;
    sym->_instanceMethods = _instanceMethods;
    sym->_returnValue = _returnValue;
    sym->_bridgeStructTypes = _bridgeStructTypes;
    sym->_bridgeBlocks = _bridgeBlocks;
    sym->_blockSymbol = _blockSymbol;
    sym->_typeIDFunctionName = _typeIDFunctionName;
    sym->_formatArgument = _formatArgument;
    sym->_isPrintfFormat = _isPrintfFormat;
    sym->_isClassMethod = _isClassMethod;
    sym->_isSelectorFirstPart = _isSelectorFirstPart;
    sym->_isCFType = _isCFType;
    sym->_cfTypeReturnsRetained = _cfTypeReturnsRetained;
    
    return sym;
    
}





static size_t FJSRoundUpToAlignment(size_t offset, size_t alignment) {
    return alignment ? ((offset + alignment - 1) / alignment) * alignment : offset;
}

- (void)parseStruct {
    
    @synchronized (self) {
        [self parseStructLocked];
    }
}

- (void)parseStructLocked {
    
    if (!_structSymbols) {
        
        // _runtimeType is in the format of {CGPoint="x"d"y"d}
        //                               or {CGRect="origin"{CGPoint}"size"{CGSize}}
        
        if (![_runtimeType hasPrefix:@"{"]) {
            printf("Trying to parse a struct in an invalid format: '%s'\n", [_runtimeType UTF8String]);
            return;
        }
        
        NSMutableArray *symbols = [NSMutableArray array];
        
        
        FJSTDTokenizer *tokenizer  = [FJSTDTokenizer tokenizerWithString:_runtimeType];
        FJSTDToken *tok            = [tokenizer nextToken];
        NSString *sv               = [tok stringValue];
        FMAssert([sv isEqualToString:@"{"]);
        (void)sv;
        
        tok            = [tokenizer nextToken];
        sv             = [tok stringValue];
        FMAssert([sv isEqualToString:_name]);
        
        tok            = [tokenizer nextToken];
        sv             = [tok stringValue];
        FMAssert([sv isEqualToString:@"="]);
        
        //debug(@"_runtimeType: '%@'", _runtimeType);
        
        // Alright. Now we're into the meat of it I guess.
        while ((tok = [tokenizer nextToken]) != [FJSTDToken EOFToken]) {
            //debug(@"[tok stringValue]: '%@'", [tok stringValue]);
            
            if ([[tok stringValue] hasPrefix:@"\""]) { // Sweet. It's the name.
                FMAssert([[tok stringValue] hasSuffix:@"\""]);
                FJSTDToken *typeToken = [tokenizer nextToken];
                if (typeToken == [FJSTDToken EOFToken]) {
                    printf("Unexpected end to struct symbols. Ending parse.\n");
                    return;
                }
                
                NSString *name = [[tok stringValue] substringWithRange:NSMakeRange(1, [[tok stringValue] length] - 2)];
                NSString *type = [typeToken stringValue];
                
                FJSStructSymbol *sym = [FJSStructSymbol new];
                [sym setName:name];
                [sym setType:[type characterAtIndex:0]];
                
                if ([type characterAtIndex:0] == _C_STRUCT_B) {
                    // Well, shit.
                    NSString *structName = [[tokenizer nextToken] stringValue];
                    [sym setStructName:structName];
#ifdef DEBUG
                    NSString *structEnd = [[tokenizer nextToken] stringValue];
                    FMAssert([structEnd isEqualToString:@"}"]);
#endif
                }
                
                if ([sym type] == _C_STRUCT_B) {
                    
                    // Need to look up the struct type, and then figure out the size of that.
                    FMAssert([sym structName]);
                    FJSSymbol *subStructSymbol = [FJSSymbol symbolForName:[sym structName]];
                    FMAssert(subStructSymbol);
                    if (!subStructSymbol) {
                        printf("%s:%d Could not find symbol for %s. Aborting.\n", __FUNCTION__, __LINE__, [[sym structName] UTF8String]);
                        return;
                    }
                    
                    
                    size_t size = [subStructSymbol structSize];
                    
                    FMAssert(size);
                    
                    [sym setSize:size];
                    [sym setAlignment:[subStructSymbol structAlignment]];
                    [symbols addObject:sym];
                }
                else {
                    
                    size_t symbolSize, symbolAlignment;
                    if (FJSGetSizeOfTypeEncoding(&symbolSize, [sym type]) && FJSGetAlignmentOfTypeEncoding(&symbolAlignment, [sym type])) {
                        [sym setSize:symbolSize];
                        [sym setAlignment:symbolAlignment];
                        [symbols addObject:sym];
                    }
                    else {
                        printf("Could not determine size for type '%c'. Ending parse.\n", [sym type]);
                        return;
                    }
                }
            }
            
        }
        
        // Fields start on a multiple of their alignment, same as the compiler does it.
        size_t offset = 0;
        for (FJSStructSymbol *ss in symbols) {
            offset = FJSRoundUpToAlignment(offset, [ss alignment]);
            [ss setOffset:offset];
            offset += [ss size];
        }
        
        _structSymbols = [symbols copy];
    }
    


    
    
}

- (NSString*)structName {
    
    FMAssert([_runtimeType hasPrefix:@"{"]);
    
    return FJSStructNameFromRuntimeType(_runtimeType);
}

- (nullable FJSStructSymbol*)structFieldNamed:(NSString*)name {
    
    [self parseStruct];
    
    for (FJSStructSymbol *ss in _structSymbols) {
        if ([[ss name] isEqualToString:name]) {
            return ss;
        }
    }
    
    return nil;
}

- (NSArray*)structFields {
    [self parseStruct];
    return _structSymbols;
}

- (size_t)structSize {
    
    // FIXME: Add an assertion that we're a struct, so we're not calling this on an argument symbol. Or maybe look up the original symbol if this is an argument?
    
    [self parseStruct];
    
    FJSStructSymbol *last = [_structSymbols lastObject];
    
    // The end is padded as well, so that arrays of the struct line up.
    return FJSRoundUpToAlignment([last offset] + [last size], [self structAlignment]);
}

- (size_t)structAlignment {
    
    [self parseStruct];
    
    size_t alignment = 0;
    for (FJSStructSymbol *ss in _structSymbols) {
        alignment = MAX(alignment, [ss alignment]);
    }
    return alignment;
}

- (void)addArgument:(FJSSymbol*)sym {
    if (!_arguments) {
        _arguments = [NSMutableArray array];
    }
    
    [_arguments addObject:sym];
}

- (void)addClassMethod:(FJSSymbol*)sym {
    if (!_classMethods) {
        _classMethods = [NSMutableArray array];
    }
    
    [_classMethods addObject:sym];
}

- (void)addInstanceMethod:(FJSSymbol*)sym {
    if (!_instanceMethods) {
        _instanceMethods = [NSMutableArray array];
    }
    
    [_instanceMethods addObject:sym];
}

- (NSString*)description {
    return [NSString stringWithFormat:@"<%@: %p %@ %@>", NSStringFromClass([self class]), (void*)self, _name, _runtimeType];
}

// FIXME: We can't override init with initInFJSRuntime:, which is a bummer. How about flopping around the order of checks in methodNamed: so that we can?"
- (void)methodNamesForInFJSRuntime:(NSString*)methodName getNoArgs:(NSString*__autoreleasing*)noArgs getWithArgs:(NSString*__autoreleasing*)withArgs {
    // timeIntervalSinceNow      -> timeIntervalSinceNowInFJSRuntime:
    // dateByAddingTimeInterval  -> dateByAddingTimeInterval:inFJSRuntime:
    // dateByAddingTimeInterval: -> dateByAddingTimeInterval:inFJSRuntime:
    
    *noArgs   = [methodName stringByAppendingString:@"InFJSRuntime:"];
    *withArgs = [methodName stringByAppendingString:@":inFJSRuntime:"];
}

// Turns a multi-part selector into the camelCase name JavaScript can call it by:
// setPixels:withOptions: -> setPixelsWithOptions
// undoStepNamed:withFunction:inFJSRuntime: -> undoStepNamedWithFunction
// lookupName gets the name to hand back to methodNamed:, without the trailing colon or the inFJSRuntime: part
// (setPixels:withOptions, undoStepNamed:withFunction). methodNamed: tries the inFJSRuntime: variants of that
// first, so a selector and its inFJSRuntime: shadow give the same lookupName and aren't counted as ambiguous.
// Returns nil for selectors that don't get a collapsed name: ones with fewer than two JavaScript arguments
// (those are already reachable as foo or foo_), ones with underscores (they can't be reached through foo_bar_
// anyway), ones with empty parts (foo::), and no argument InFJSRuntime: shadow selectors.
static NSString *FJSCollapsedNameForSelectorName(NSString *selectorName, NSString *__autoreleasing *lookupName) {
    
    if ([selectorName rangeOfString:@"_"].location != NSNotFound) {
        return nil;
    }
    
    if ([selectorName hasSuffix:@"InFJSRuntime:"]) {
        return nil;
    }
    
    NSString *baseName = selectorName;
    if ([baseName hasSuffix:@":inFJSRuntime:"]) {
        baseName = [baseName substringToIndex:[baseName length] - [@"inFJSRuntime:" length]];
    }
    
    NSArray<NSString*> *parts = [baseName componentsSeparatedByString:@":"];
    
    // "setPixels:withOptions:" splits into @[@"setPixels", @"withOptions", @""].
    if ([parts count] < 3 || [[parts lastObject] length]) {
        return nil;
    }
    
    NSMutableString *collapsed = [NSMutableString string];
    for (NSUInteger idx = 0; idx < [parts count] - 1; idx++) {
        
        NSString *part = parts[idx];
        if (![part length]) {
            return nil;
        }
        
        if (idx == 0) {
            [collapsed appendString:part];
        }
        else {
            [collapsed appendString:[[part substringToIndex:1] uppercaseString]];
            [collapsed appendString:[part substringFromIndex:1]];
        }
    }
    
    *lookupName = [baseName substringToIndex:[baseName length] - 1];
    
    return collapsed;
}

// Returns a map of collapsed name -> lookup name for every multi-part method on the class (walking up
// superclasses). If two different selectors collapse to the same name, the value is NSNull so that we
// refuse to guess. The maps are built once per class and cached.
static NSDictionary<NSString*, id> *FJSCollapsedSelectorMapForClass(Class c, BOOL isClassMethod) {

    static NSMapTable *instanceMaps;
    static NSMapTable *classMaps;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instanceMaps = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality valueOptions:NSPointerFunctionsStrongMemory];
        classMaps    = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality valueOptions:NSPointerFunctionsStrongMemory];
    });

    NSMapTable *maps = isClassMethod ? classMaps : instanceMaps;

    @synchronized (maps) {

        NSDictionary *map = [maps objectForKey:c];
        if (map) {
            return map;
        }

        NSMutableDictionary *newMap = [NSMutableDictionary dictionary];

        for (Class k = c; k; k = class_getSuperclass(k)) {

            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(isClassMethod ? object_getClass(k) : k, &methodCount);

            for (unsigned int idx = 0; idx < methodCount; idx++) {

                NSString *selectorName = NSStringFromSelector(method_getName(methods[idx]));
                NSString *lookupName = nil;
                NSString *collapsed = FJSCollapsedNameForSelectorName(selectorName, &lookupName);
                if (!collapsed) {
                    continue;
                }

                id existing = newMap[collapsed];
                if (!existing) {
                    newMap[collapsed] = lookupName;
                }
                else if (![existing isEqual:lookupName]) {
                    newMap[collapsed] = [NSNull null];
                }
            }

            free(methods);
        }

        [maps setObject:newMap forKey:c];

        return newMap;
    }
}

// The names which come before the first colon, for every method on the class (and its superclasses) that takes two or more arguments from JavaScript.
// setObject:forKey: -> setObject. The sets are built once per class and cached.
static NSSet<NSString*> *FJSSelectorFirstPartsForClass(Class c, BOOL isClassMethod) {
    
    static NSMapTable *instanceSets;
    static NSMapTable *classSets;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instanceSets = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality valueOptions:NSPointerFunctionsStrongMemory];
        classSets    = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality valueOptions:NSPointerFunctionsStrongMemory];
    });
    
    NSMapTable *sets = isClassMethod ? classSets : instanceSets;
    
    @synchronized (sets) {
        
        NSSet *set = [sets objectForKey:c];
        if (set) {
            return set;
        }
        
        NSMutableSet *newSet = [NSMutableSet set];
        
        for (Class k = c; k; k = class_getSuperclass(k)) {
            
            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(isClassMethod ? object_getClass(k) : k, &methodCount);
            
            for (unsigned int idx = 0; idx < methodCount; idx++) {
                
                NSString *selectorName = NSStringFromSelector(method_getName(methods[idx]));
                if ([selectorName hasSuffix:@":inFJSRuntime:"]) {
                    selectorName = [selectorName substringToIndex:[selectorName length] - [@"inFJSRuntime:" length]];
                }
                
                // "setObject:forKey:" splits into @[@"setObject", @"forKey", @""].
                NSArray<NSString*> *parts = [selectorName componentsSeparatedByString:@":"];
                if ([parts count] > 2 && [parts[0] length]) {
                    [newSet addObject:parts[0]];
                }
            }
            
            free(methods);
        }
        
        [sets setObject:newSet forKey:c];
        
        return newSet;
    }
}

// Is this argument a printf style format? The runtime doesn't know about these, but bridgesupport does.
static BOOL FJSIsPrintfFormat(Class c, SEL selector, BOOL isClassMethod, NSInteger index) {
    
    for (Class k = c; k; k = class_getSuperclass(k)) {
        
        FJSSymbol *classSymbol = [FJSSymbol symbolForName:NSStringFromClass(k)];
        
        for (FJSSymbol *method in isClassMethod ? [classSymbol classMethods] : [classSymbol instanceMethods]) {
            if ([method formatArgument] && [method selector] == selector) {
                return [[method formatArgument] integerValue] == index;
            }
        }
    }
    
    return NO;
}

// The runtime encodes typedef'd structs without a tag as {?=qqq}, but bridgesupport knows their names. If the bridgesupport
// entry for this method names the struct, and its fields match the encoding, return a type with the name in it
// ({NSOperatingSystemVersion=qqq}) so the fields can be looked up. Otherwise, return the type unchanged.
static NSString *FJSNamedStructType(NSString *type, Class c, SEL selector, BOOL isClassMethod, NSInteger index) {
    
    if (![type hasPrefix:@"{?="]) {
        return type;
    }
    
    NSString *fields = [type substringFromIndex:[@"{?" length]];
    
    for (Class k = c; k; k = class_getSuperclass(k)) {
        
        FJSSymbol *classSymbol = [FJSSymbol symbolForName:NSStringFromClass(k)];
        
        for (FJSSymbol *method in isClassMethod ? [classSymbol classMethods] : [classSymbol instanceMethods]) {
            
            NSString *bridgeType = [[method bridgeStructTypes] objectForKey:@(index)];
            if (!bridgeType || [method selector] != selector || ![bridgeType hasSuffix:fields]) {
                continue;
            }
            
            NSString *name = FJSStructNameFromRuntimeType(bridgeType);
            FJSSymbol *structSymbol = name ? [FJSSymbol symbolForName:name] : nil;
            if (![[structSymbol symbolType] isEqualToString:@"struct"]) {
                continue;
            }
            
            // {NSOperatingSystemVersion="majorVersion"q"minorVersion"q"patchVersion"q} -> {NSOperatingSystemVersion=qqq}
            // These have to match, since the bridgesupport definition is where we get the field offsets. (It has NSDecimal's bitfields as ints).
            NSString *definition = [[structSymbol runtimeType] stringByReplacingOccurrencesOfString:@"\"[^\"]*\"" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, [[structSymbol runtimeType] length])];
            NSString *namedType = [NSString stringWithFormat:@"{%@%@", name, fields];
            if ([definition isEqualToString:namedType]) {
                return namedType;
            }
        }
    }
    
    return type;
}

- (FJSSymbol*)methodNamed:(NSString*)methodName isClass:(BOOL)isClassMethod {
    
    // foo['under_score:'](1) is already a selector, so any underscores belong there. If that doesn't work out, it might be a mix of the two (foo:bar_).
    if ([methodName rangeOfString:@":"].location != NSNotFound) {
        
        NSString *selectorName = [methodName hasSuffix:@":"] ? methodName : [methodName stringByAppendingString:@":"];
        FJSSymbol *symbol = [self methodNamed:selectorName isClass:isClassMethod isSelectorName:YES allowCollapsedLookup:NO];
        if (symbol) {
            return symbol;
        }
    }
    
    return [self methodNamed:methodName isClass:isClassMethod isSelectorName:NO allowCollapsedLookup:YES];
}

- (FJSSymbol*)methodNamed:(NSString*)methodName isClass:(BOOL)isClassMethod isSelectorName:(BOOL)isSelectorName allowCollapsedLookup:(BOOL)allowCollapsedLookup {

    assert([[self symbolType] isEqualToString:@"class"]);
    
    NSString *originalMethodName = methodName;
    NSArray *methodLookupOrder   = nil;
    
    if (isSelectorName) {
        // foo:bar: -> foo:bar:inFJSRuntime:
        methodLookupOrder = @[[methodName stringByAppendingString:@"inFJSRuntime:"], methodName];
    }
    else {
        methodName = [methodName stringByReplacingOccurrencesOfString:@"_" withString:@":"];
        
        NSString *methodNameWithArgAdded = [methodName stringByAppendingString:@":"];
        NSString *inFJSRuntimeNA, *inFJSRuntimeA;
        [self methodNamesForInFJSRuntime:methodName getNoArgs:&inFJSRuntimeNA getWithArgs:&inFJSRuntimeA];
        
        methodLookupOrder = @[inFJSRuntimeNA, inFJSRuntimeA, methodName, methodNameWithArgAdded];
    }
    
    // Figure out which of these the class really implements before looking at symbols we already know about. Otherwise a
    // cached (or a superclass's) foo: would be picked for foo() even when there's a foo, depending on what was called first.
    Class c = NSClassFromString([self name]);
    for (NSString *methodLookup in methodLookupOrder) {
        SEL lookupSelector = NSSelectorFromString(methodLookup);
        if (isClassMethod ? class_getClassMethod(c, lookupSelector) : class_getInstanceMethod(c, lookupSelector)) {
            methodLookupOrder = @[methodLookup];
            methodName = methodLookup;
            break;
        }
    }
    
    for (FJSSymbol *sym in isClassMethod ? _classMethods : _instanceMethods) {
        for (NSString *methodLookup in methodLookupOrder) {
            if ([[sym name] isEqualToString:methodLookup]) {
                return sym;
            }
        }
    }
    
    // Let's look in bridge support for superclass instances of this method.
    Class superClass = [NSClassFromString(_name) superclass];
    while (superClass) {
        NSString *superClassName = NSStringFromClass(superClass);
        FJSSymbol *superClassSymbol = [FJSSymbol symbolForName:superClassName];
        if (superClassSymbol) {
            // No collapsed lookup here: an exact match on our own class (checked below) has to win over a collapsed match on a superclass.
            FJSSymbol *methodSymbol = [superClassSymbol methodNamed:methodName isClass:isClassMethod isSelectorName:isSelectorName allowCollapsedLookup:NO];
            if (methodSymbol) {
                return methodSymbol;
            }
        }
        
        superClass = [superClass superclass];
    }
    
    
    
    // OK, it wasn't part of the bridge xml file. Let's look it up in the runtime.
    assert(c); // We have to exist, right?
    
    SEL selector = nil;
    Method method = nil;
    
    for (NSString *methodLookup in methodLookupOrder) {
        selector = NSSelectorFromString(methodLookup);
        method = isClassMethod ? class_getClassMethod(c, selector) : class_getInstanceMethod(c, selector);
        if (method) {
            methodName = methodLookup;
            break;
        }
    }
    
    if (method) {
        
        FJSSymbol *methodSymbol = [FJSSymbol new];
        [methodSymbol setName:methodName];
        [methodSymbol setSymbolType:@"method"];
        [methodSymbol setIsClassMethod:isClassMethod];
        
        NSMethodSignature *methodSignature = isClassMethod ? [c methodSignatureForSelector:selector] : [c instanceMethodSignatureForSelector:selector];
        assert(methodSignature);
        
        if ([methodSignature methodReturnType]) {
            FJSSymbol *returnValue = [FJSSymbol new];
            [returnValue setRuntimeType:FJSNamedStructType([NSString stringWithFormat:@"%s", [methodSignature methodReturnType]], c, selector, isClassMethod, -1)];
            [returnValue setSymbolType:@"retval"];
            [methodSymbol setReturnValue:returnValue];
        }
        
        
        for (NSUInteger idx = 2; idx < [methodSignature numberOfArguments]; idx++) {
            
            if (![methodSymbol arguments]) {
                [methodSymbol setArguments:[NSMutableArray array]];
            }
            
            FJSSymbol *argument = [FJSSymbol new];
            [argument setRuntimeType:FJSNamedStructType([NSString stringWithFormat:@"%s", [methodSignature getArgumentTypeAtIndex:idx]], c, selector, isClassMethod, (NSInteger)idx - 2)];
            [argument setIsPrintfFormat:FJSIsPrintfFormat(c, selector, isClassMethod, (NSInteger)idx - 2)];
            [[methodSymbol arguments] addObject:argument];
        }
        
        [methodSymbol unmangleArgs];
        
        [(isClassMethod ? [self classMethods] : [self instanceMethods]) addObject:methodSymbol];

        return methodSymbol;
    }

    // Last chance: setPixelsWithOptions -> setPixels:withOptions:
    // Only for plain names (no underscores), so foo_bar_ keeps meaning exactly foo:bar:.
    if (allowCollapsedLookup && [originalMethodName length] && [originalMethodName rangeOfString:@"_"].location == NSNotFound) {

        id lookupName = FJSCollapsedSelectorMapForClass(c, isClassMethod)[originalMethodName];
        if ([lookupName isKindOfClass:[NSString class]]) {
            // Look the real selector up the normal way, so bridge support types and inFJSRuntime: variants are used.
            return [self methodNamed:lookupName isClass:isClassMethod isSelectorName:NO allowCollapsedLookup:NO];
        }
    }

    return nil;

}

+ (FJSSymbol*)symbolForBlockTypeEncoding:(const char*)typeEncoding {
    
    NSMethodSignature *methodSignature = [NSMethodSignature signatureWithObjCTypes:typeEncoding];
    // FIXME: Refactor symbolForBlockTypeEncoding with methodNamed:(NSString*)methodName isClass:(BOOL)isClassMethod
    FJSSymbol *methodSymbol = [FJSSymbol new];
    [methodSymbol setName:[NSString stringWithFormat:@"%s", typeEncoding]];
    [methodSymbol setSymbolType:@"block"];
    
    if ([methodSignature methodReturnType]) {
        FJSSymbol *returnValue = [FJSSymbol new];
        [returnValue setRuntimeType:[NSString stringWithFormat:@"%s", [methodSignature methodReturnType]]];
        [returnValue setSymbolType:@"retval"];
        [methodSymbol setReturnValue:returnValue];
    }
    
    for (NSUInteger idx = 1; idx < [methodSignature numberOfArguments]; idx++) {
        
        if (![methodSymbol arguments]) {
            [methodSymbol setArguments:[NSMutableArray array]];
        }
        
        FJSSymbol *argument = [FJSSymbol new];
        [argument setRuntimeType:[NSString stringWithFormat:@"%s", [methodSignature getArgumentTypeAtIndex:idx]]];
        [[methodSymbol arguments] addObject:argument];
    }
    
    [methodSymbol unmangleArgs]; // {_NSRange=QQ} -> {NSRange=QQ}, same as methods and functions.
    
    return methodSymbol;
}

- (nullable FJSSymbol*)blockSymbolForArgumentAtIndex:(NSUInteger)idx onObject:(nullable id)object {
    
    FJSSymbol *argument = idx < [_arguments count] ? [_arguments objectAtIndex:idx] : nil;
    
    if ([argument blockSymbol]) {
        return [argument blockSymbol];
    }
    
    NSString *type = [argument runtimeType];
    if ([type hasPrefix:@"@?<"] && [type hasSuffix:@">"]) {
        // The signature for a block has the full types for any blocks it takes: @?<v@?@"NSString"B>
        return [FJSSymbol symbolForBlockTypeEncoding:[[type substringWithRange:NSMakeRange(3, [type length] - 4)] UTF8String]];
    }
    
    if (!object || !_name) {
        return nil;
    }
    
    // The runtime only knows that methods take a block, and not what kind. But bridgesupport does.
    SEL selector = NSSelectorFromString(_name);
    BOOL isClass = object == [object class];
    
    @synchronized ([FJSSymbolManager sharedManager]) {
        
        for (Class k = [object class]; k; k = class_getSuperclass(k)) {
            
            FJSSymbol *classSymbol = [FJSSymbol symbolForName:NSStringFromClass(k)];
            
            for (FJSSymbol *method in isClass ? [classSymbol classMethods] : [classSymbol instanceMethods]) {
                if ([method selector] == selector && [[method bridgeBlocks] objectForKey:@(idx)]) {
                    return [[method bridgeBlocks] objectForKey:@(idx)];
                }
            }
        }
    }
    
    return nil;
}

- (FJSSymbol*)classMethodNamed:(NSString*)name {
    return [self methodNamed:name isClass:YES];
}

- (FJSSymbol*)instanceMethodNamed:(NSString*)name {
    return [self methodNamed:name isClass:NO];
}


+ (nullable FJSSymbol*)symbolForName:(NSString*)name {
    return [self symbolForName:name inObject:nil];
}

+ (nullable FJSSymbol*)symbolForName:(NSString*)name inObject:(nullable id)object {
    
    // Every runtime shares the one symbol manager, and symbols are filled in as they're asked for.
    @synchronized ([FJSSymbolManager sharedManager]) {
        return [self lockedSymbolForName:name inObject:object];
    }
}

+ (nullable FJSSymbol*)symbolForSelectorName:(NSString*)selectorName inObject:(id)object {
    
    FMAssert([selectorName hasSuffix:@":"]);
    
    @synchronized ([FJSSymbolManager sharedManager]) {
        FJSSymbol *classSymbol = [self symbolForName:NSStringFromClass([object class]) inObject:nil];
        return [classSymbol methodNamed:selectorName isClass:(object == [object class]) isSelectorName:YES allowCollapsedLookup:NO];
    }
}

+ (nullable FJSSymbol*)symbolForSelectorFirstPart:(NSString*)name inObject:(id)object {
    
    BOOL isClassMethod = object == [object class];
    
    if (![FJSSelectorFirstPartsForClass([object class], isClassMethod) containsObject:name]) {
        return nil;
    }
    
    FJSSymbol *symbol = [FJSSymbol new];
    [symbol setName:name];
    [symbol setSymbolType:@"method"];
    [symbol setIsClassMethod:isClassMethod];
    [symbol setIsSelectorFirstPart:YES];
    
    return symbol;
}

- (nullable NSString*)selectorFirstPart {
    
    if (_isSelectorFirstPart) {
        return _name;
    }
    
    if (![_symbolType isEqualToString:@"method"]) {
        return nil;
    }
    
    // foo, foo:, fooInFJSRuntime:, and foo:inFJSRuntime: are all foo.
    NSString *firstPart = _name;
    for (NSString *suffix in @[@"InFJSRuntime:", @"inFJSRuntime:"]) {
        if ([firstPart hasSuffix:suffix]) {
            firstPart = [firstPart substringToIndex:[firstPart length] - [suffix length]];
            break;
        }
    }
    
    if ([firstPart hasSuffix:@":"]) {
        firstPart = [firstPart substringToIndex:[firstPart length] - 1];
    }
    
    return [firstPart length] && [firstPart rangeOfString:@":"].location == NSNotFound ? firstPart : nil;
}

+ (nullable FJSSymbol*)lockedSymbolForName:(NSString*)name inObject:(nullable id)object {
    
    if (!object) {
        // This is just a simple lookup.
        
        FJSSymbol *sym = [[[FJSSymbolManager sharedManager] symbols] objectForKey:name];
        
        if (!sym) {
            // Maybe we're looking for a class that's not in bridge support?
            // Let's check the objc runtime. Or should we look at superclasses?
            
            Class objCClass = NSClassFromString(name);
            if (objCClass) {
                sym = [[FJSSymbol alloc] init];
                [sym setSymbolType:@"class"];
                [sym setName:name];
                
                [[FJSSymbolManager sharedManager] addSymbol:sym];
            }
        }
        
        return sym;
    }
    
    return [self methodSymbolNamed:name inClass:[object class] isClassMethod:(object == [object class])];
    
}

+ (FJSSymbol*)methodSymbolNamed:(NSString*)name inClass:(Class)class isClassMethod:(BOOL)isClassMethod {
    
    FMAssert(name);
    FMAssert(class);
    
    // FIXME: Can we sanitize or change names here? __NSCFString to NSString?"
    
    // Let's find our class symbol first.
    FJSSymbol *classSymbol = [self symbolForName:NSStringFromClass(class) inObject:nil];
    
    FJSSymbol *methodSymbol = [classSymbol methodNamed:name isClass:isClassMethod];
    
    return methodSymbol;
}

+ (FJSSymbol*)symbolForCFType:(NSString*)cftype {
    
    cftype = [cftype stringByReplacingOccurrencesOfString:@"^{__" withString:@"^{"];
    
    @synchronized ([FJSSymbolManager sharedManager]) {
        return [[[FJSSymbolManager sharedManager] cfTypeToSymbolLUT] objectForKey:cftype];
    }
}

// Cocoa's ownership rule: a selector is in the init/new/copy/mutableCopy family when it starts with that
// word and the next character isn't a lowercase letter (so initWithFoo: and newThing count, but initialize doesn't).
static BOOL FJSSelectorHasOwnershipPrefix(NSString *selectorName, NSString *prefix) {
    
    if (![selectorName hasPrefix:prefix]) {
        return NO;
    }
    
    if ([selectorName length] == [prefix length]) {
        return YES;
    }
    
    unichar next = [selectorName characterAtIndex:[prefix length]];
    return ![[NSCharacterSet lowercaseLetterCharacterSet] characterIsMember:next];
}

- (BOOL)returnsRetained {
    
    if (_cfTypeReturnsRetained) {
        return YES;
    }
    
    // alloc is deliberately left out: its +1 is held by the FJSValue wrapping it, and init returning self would otherwise be counted twice.
    // create isn't here because it's only special for C functions. A method named createFoo returns an autoreleased object, and we'd over-release it.
    if ([_symbolType isEqualToString:@"method"]) {
        return (FJSSelectorHasOwnershipPrefix(_name, @"init") ||
                FJSSelectorHasOwnershipPrefix(_name, @"new") ||
                FJSSelectorHasOwnershipPrefix(_name, @"copy") ||
                FJSSelectorHasOwnershipPrefix(_name, @"mutableCopy"));
    }
    
    NSLog(@"Programming error: asking if returnsRetained on a symbol of type: %@", _symbolType);
    FMAssert(NO);
    
    return NO;
}

- (BOOL)isPointer {
    
    if ([_runtimeType hasPrefix:@"^"]) {
        return YES;
    }
    
    return NO;
    
}


- (void)setRuntimeType:(NSString *)runtimeType {
    
    // Method signatures carry qualifiers in front of the real type, like 'r*' for const char * or 'o^@' for an out
    // NSError**. Nothing downstream wants those, so strip them here where every runtime type comes through.
    static NSCharacterSet *qualifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        qualifiers = [NSCharacterSet characterSetWithCharactersInString:@"rnNoORVA"];
    });
    
    NSUInteger idx = 0;
    while (idx < [runtimeType length] && [qualifiers characterIsMember:[runtimeType characterAtIndex:idx]]) {
        idx++;
    }
    
    _runtimeType = idx ? [runtimeType substringFromIndex:idx] : runtimeType;
}

- (void)unmangleArgs {
    
    // ^{__CFAllocator=}'/>
    
    _runtimeType = [_runtimeType stringByReplacingOccurrencesOfString:@"{_" withString:@"{"];
    _runtimeType = [_runtimeType stringByReplacingOccurrencesOfString:@"{__" withString:@"{"];
    
    [_returnValue     unmangleArgs];
    [_arguments       makeObjectsPerformSelector:@selector(unmangleArgs)];
    [_classMethods    makeObjectsPerformSelector:@selector(unmangleArgs)];
    [_instanceMethods makeObjectsPerformSelector:@selector(unmangleArgs)];
    
    /*
    Gus, this is where you are promiting ^{CGImage=} to CGImageRef
    
    <function name='CGImageCreateCopy'>
    <arg type='^{CGImage=}'/>
    <retval already_retained='true' type='^{CGImage=}'/>
    </function>*/
}

@end


@implementation FJSStructSymbol

@end

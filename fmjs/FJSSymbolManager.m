//
//  FJSBridgeParser.m
//  yd
//
//  Created by August Mueller on 8/21/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import "FJSSymbolManager.h"
#import "FJSSymbol.h"
#import "FJS.h"
#import "FJSUtil.h"
#import "TDConglomerate.h"

@import ObjectiveC;

@interface FJSSymbol (Private)
- (FJSSymbol*)methodNamed:(NSString*)name isClass:(BOOL)isClassMethod;
@end

@interface FJSSymbolManager ()

@property (strong) FJSSymbol *currentFunction;
@property (strong) FJSSymbol *currentClass;
@property (strong) FJSSymbol *currentMethod;
@property (strong) FJSSymbol *currentCFType;
@property (assign) NSInteger methodTypeDepth; // Greater than 1 when we're in the arguments of a block or function pointer.
@property (assign) NSInteger functionTypeDepth;
@property (strong) NSMutableArray *currentTypes; // The <arg>s and <retval>s we're inside of. Blocks are a FJSSymbol, and everything else is a NSNull.
@property (strong) NSMutableDictionary *symbols;
@property (strong) NSMutableDictionary *cfTypeToSymbolLUT;
@property (strong) NSArray *symNames;

@end

static FJSSymbolManager *FJSSymbolManagerSharedInstance = nil;

@implementation FJSSymbolManager

+ (instancetype)sharedManager {
    
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        FJSSymbolManagerSharedInstance = [[self alloc] init];
    });
    
    
    return FJSSymbolManagerSharedInstance;
    
}

- (instancetype)init {
    
    assert(!FJSSymbolManagerSharedInstance);
    
    self = [super init];
    if (self) {
        _symbols = [NSMutableDictionary dictionary];
        _cfTypeToSymbolLUT = [NSMutableDictionary dictionary];
    }
    
    return self;
}

- (NSArray*)symbolNames {
    
    @synchronized (self) {
        
        if ([_symNames count] != [_symbols count]) {
            _symNames = [[_symbols allKeys] sortedArrayUsingSelector:@selector(compare:)];
        }
        
        return _symNames;
    }
}

- (void)addSymbol:(FJSSymbol*)symbol {
    
    if (![symbol name]) {
        FMAssert(NO);
        NSLog(@"addSymbol: ignoring symbol given without name: %@", symbol);
        return;
    }
    
    @synchronized (self) {
        
        if ([_symbols objectForKey:[symbol name]]) {
            NSLog(@"addSymbol: replacing symbol %@", [symbol name]);
            FMAssert(NO);
        }
        
        [_symbols setObject:symbol forKey:[symbol name]];
        
    }
    
}

- (void)parseBridgeFileAtPath:(NSString*)bridgePath {
    
    @synchronized (self) {
        
        NSXMLParser *p = [[NSXMLParser alloc] initWithContentsOfURL:[NSURL fileURLWithPath:bridgePath]];
        
        [p setDelegate:self];
        
        [p parse];
    }
}

- (void)parseBridgeString:(NSString*)str {
    
    @synchronized (self) {
        
        NSXMLParser *p = [[NSXMLParser alloc] initWithData:[str dataUsingEncoding:NSUTF8StringEncoding]];
        
        [p setDelegate:self];
        
        [p parse];
    }
}

- (void)parserDidStartDocument:(NSXMLParser *)parser {
    
}

- (void)parserDidEndDocument:(NSXMLParser *)parser {
    
}


//// DTD handling methods for various declarations.
//- (void)parser:(NSXMLParser *)parser foundNotationDeclarationWithName:(NSString *)name publicID:(nullable NSString *)publicID systemID:(nullable NSString *)systemID;
//
//- (void)parser:(NSXMLParser *)parser foundUnparsedEntityDeclarationWithName:(NSString *)name publicID:(nullable NSString *)publicID systemID:(nullable NSString *)systemID notationName:(nullable NSString *)notationName;
//
//- (void)parser:(NSXMLParser *)parser foundAttributeDeclarationWithName:(NSString *)attributeName forElement:(NSString *)elementName type:(nullable NSString *)type defaultValue:(nullable NSString *)defaultValue;
//
//- (void)parser:(NSXMLParser *)parser foundElementDeclarationWithName:(NSString *)elementName model:(NSString *)model;
//
//- (void)parser:(NSXMLParser *)parser foundInternalEntityDeclarationWithName:(NSString *)name value:(nullable NSString *)value;
//
//- (void)parser:(NSXMLParser *)parser foundExternalEntityDeclarationWithName:(NSString *)name publicID:(nullable NSString *)publicID systemID:(nullable NSString *)systemID;


// sent when the parser finds an element start tag.
// In the case of the cvslog tag, the following is what the delegate receives:
//   elementName == cvslog, namespaceURI == http://xml.apple.com/cvslog, qualifiedName == cvslog
// In the case of the radar tag, the following is what's passed in:
//    elementName == radar, namespaceURI == http://xml.apple.com/radar, qualifiedName == radar:radar
// If namespace processing >isn't< on, the xmlns:radar="http://xml.apple.com/radar" is returned as an attribute pair, the elementName is 'radar:radar' and there is no qualifiedName.
// Apple's bridgesupport generator clamps NSIntegerMax / NSUIntegerMax enums to -1, so `location == NSNotFound`
// would never be true in JS. Use the compiled constants for the ones we know about.
+ (NSDictionary *)enumValueOverrides {
    static NSDictionary *overrides;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        overrides = @{
            @"NSNotFound":             [NSString stringWithFormat:@"%ld", (long)NSNotFound],
            @"NSAnyEventMask":         [NSString stringWithFormat:@"%lu", (unsigned long)NSUIntegerMax],
            @"NSTextCheckingAllTypes": [NSString stringWithFormat:@"%lu", (unsigned long)NSUIntegerMax],
        };
    });
    
    return overrides;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName namespaceURI:(nullable NSString *)namespaceURI qualifiedName:(nullable NSString *)qName attributes:(NSDictionary<NSString *, NSString *> *)attributeDict {
    
    
    FJSSymbol *sym = [[FJSSymbol alloc] init];
    [sym setSymbolType:elementName];
    [sym setName:[attributeDict objectForKey:@"name"]];
    
    
    
    NSString *type = [attributeDict objectForKey:@"type64"];
    if (!type) {
        type = [attributeDict objectForKey:@"type"];
    }
    
    if (type) {
        type = [type stringByRemovingPercentEncoding];
        
        while ([type rangeOfString:@"{_"].location != NSNotFound) {
            type = [type stringByReplacingOccurrencesOfString:@"{_" withString:@"{"];
        }
        
        [sym setRuntimeType:type];
    }
    
    
    if ([elementName isEqualToString:@"enum"]) {
        
        NSString *knownValue = [[FJSSymbolManager enumValueOverrides] objectForKey:[sym name]];
        
        if (knownValue) {
            [sym setRuntimeValue:knownValue];
        }
        else if ([attributeDict objectForKey:@"value64"]) {
            [sym setRuntimeValue:[attributeDict objectForKey:@"value64"]];
        }
        else {
            
            if (![[attributeDict objectForKey:@"ignore"] boolValue]) {
                FMAssert([attributeDict objectForKey:@"value"]);
                [sym setRuntimeValue:[attributeDict objectForKey:@"value"]];
            }
            
        }
    }
    else if ([elementName isEqualToString:@"function"]) {
        _currentFunction = sym;
        _functionTypeDepth = 0;
        _currentTypes = [NSMutableArray array];
    }
    else if ([elementName isEqualToString:@"class"]) {
        
        _currentClass = [_symbols objectForKey:[sym name]];
        if (!_currentClass) {
            _currentClass = sym;
        }
        else {
            sym = nil;
        }
    }
    else if ([elementName isEqualToString:@"method"]) {
        _currentMethod = sym;
        _methodTypeDepth = 0;
        _currentTypes = [NSMutableArray array];
        NSString *s = [attributeDict objectForKey:@"selector"];
        if (s) {
            [sym setSelector:NSSelectorFromString(s)];
        }
        else {
            NSLog(@"There's a method in the bridgesupport for %@ without a selector", [_currentClass name]);
            sym = nil;
            _currentMethod = nil;
        }
    }
    else if ([elementName isEqualToString:@"cftype"]) {
        _currentCFType = sym;
        [_currentCFType setIsCFType:YES];
        [_currentCFType setTypeIDFunctionName:[attributeDict objectForKey:@"gettypeid_func"]];
        FMAssert(_currentCFType);
        FMAssert(type);
        if (_currentCFType && type) {
            [_cfTypeToSymbolLUT setObject:_currentCFType forKey:type];
        }
        
        
#ifdef DEBUG
        // <cftype gettypeid_func='CGImageGetTypeID' name='CGImageRef' tollfree='__NSCFType' type='^{CGImage=}'/>
      // Well, are there types that don't start with C?
        FMAssert([[attributeDict objectForKey:@"name"] hasPrefix:@"C"]);
#endif
    }
    
    
    FJSSymbol *blockSymbol = nil;
    if ((_currentMethod || _currentFunction) && ([elementName isEqualToString:@"arg"] || [elementName isEqualToString:@"retval"])) {
        
        FJSSymbol *outerBlock = [[_currentTypes lastObject] isKindOfClass:[FJSSymbol class]] ? [_currentTypes lastObject] : nil;
        
        if ([elementName isEqualToString:@"arg"]) {
            [outerBlock addArgument:sym];
        }
        else {
            [outerBlock setReturnValue:sym];
        }
        
        if ([type hasPrefix:@"@?"]) {
            blockSymbol = [FJSSymbol new];
            [blockSymbol setSymbolType:@"block"];
            [sym setBlockSymbol:blockSymbol];
        }
        
        [_currentTypes addObject:blockSymbol ? blockSymbol : [NSNull null]];
    }
    
    if (_currentMethod && ([elementName isEqualToString:@"arg"] || [elementName isEqualToString:@"retval"])) {
        
        _methodTypeDepth++;
        
        if (_methodTypeDepth == 1 && blockSymbol && [elementName isEqualToString:@"arg"]) {
            
            if (![_currentMethod bridgeBlocks]) {
                [_currentMethod setBridgeBlocks:[NSMutableDictionary dictionary]];
            }
            
            [[_currentMethod bridgeBlocks] setObject:blockSymbol forKey:@([[attributeDict objectForKey:@"index"] integerValue])];
        }
        
        if (_methodTypeDepth == 1 && [[attributeDict objectForKey:@"printf_format"] boolValue]) {
            [_currentMethod setFormatArgument:@([[attributeDict objectForKey:@"index"] integerValue])];
        }
        
        // Hang on to the names of structs, since the runtime doesn't always have them. See FJSNamedStructType.
        if (_methodTypeDepth == 1 && [type hasPrefix:@"{"]) {
            
            if (![_currentMethod bridgeStructTypes]) {
                [_currentMethod setBridgeStructTypes:[NSMutableDictionary dictionary]];
            }
            
            NSInteger index = [elementName isEqualToString:@"retval"] ? -1 : [[attributeDict objectForKey:@"index"] integerValue];
            [[_currentMethod bridgeStructTypes] setObject:type forKey:@(index)];
        }
    }
    
    // Arguments which are blocks or function pointers have their own <arg>s and <retval>s inside of them. Those don't belong to the function.
    BOOL isFunctionType = _currentFunction && ([elementName isEqualToString:@"arg"] || [elementName isEqualToString:@"retval"]);
    if (isFunctionType) {
        _functionTypeDepth++;
        isFunctionType = _functionTypeDepth == 1;
    }
    
    if (isFunctionType && [elementName isEqualToString:@"arg"]) {
        
        // Bookmark: 98335485-e79d-4ad3-b2d1-91a4c4c56da1
        FJSSymbol *cfSym = [_cfTypeToSymbolLUT objectForKey:type];
        if (cfSym) {
            sym = cfSym;
        }
        else {
            [sym setIsPrintfFormat:[[attributeDict objectForKey:@"printf_format"] boolValue]];
        }
        FMAssert(sym);
        if (sym) {
            [_currentFunction addArgument:sym];
        }
    }
    else if (isFunctionType && [elementName isEqualToString:@"retval"]) {
        
        if (!type) {
            [sym setRuntimeType:@"v"]; // We don't know what it is, so we can't do anything with it.
        }
        
        // Bookmark: 98335485-e79d-4ad3-b2d1-91a4c4c56da1
        FJSSymbol *cfSym = [_cfTypeToSymbolLUT objectForKey:type];
        if (cfSym) {
            sym = [cfSym copy];
            [sym setSymbolType:@"retval"];
        }
        
        if ([[attributeDict objectForKey:@"already_retained"] boolValue]) {
            [_currentFunction setCfTypeReturnsRetained:YES];
        }
        FMAssert(sym);
        if (sym) {
            [_currentFunction setReturnValue:sym];
        }
    }
    else if (_currentClass && [elementName isEqualToString:@"method"]) {
        
        if ([[attributeDict objectForKey:@"class_method"] boolValue]) {
            if (sym) {
                [_currentClass addClassMethod:sym];
            }
        }
        else {
            if (sym) {
                [_currentClass addInstanceMethod:sym];
            }
        }
    }
    
    if ([sym name] && ([elementName isEqualToString:@"class"] || [elementName isEqualToString:@"constant"] || [elementName isEqualToString:@"function"] || [elementName isEqualToString:@"enum"] || [elementName isEqualToString:@"struct"] || [elementName isEqualToString:@"cftype"])) {
        [_symbols setObject:sym forKey:[sym name]];
    }
    
}

// sent when an end tag is encountered. The various parameters are supplied as above.
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName namespaceURI:(nullable NSString *)namespaceURI qualifiedName:(nullable NSString *)qName {
    
    if ((_currentMethod || _currentFunction) && ([elementName isEqualToString:@"arg"] || [elementName isEqualToString:@"retval"])) {
        [_currentTypes removeLastObject];
    }
    
    if ([elementName isEqualToString:@"function"]) {
        _currentFunction = nil;
    }
    else if ([elementName isEqualToString:@"class"]) {
        _currentClass = nil;
    }
    else if ([elementName isEqualToString:@"method"]) {
        _currentMethod = nil;
    }
    else if (_currentMethod && ([elementName isEqualToString:@"arg"] || [elementName isEqualToString:@"retval"])) {
        _methodTypeDepth--;
    }
    else if (_currentFunction && ([elementName isEqualToString:@"arg"] || [elementName isEqualToString:@"retval"])) {
        _functionTypeDepth--;
    }
    else if ([elementName isEqualToString:@"cftype"]) {
        _currentCFType = nil;
    }
}


//- (void)parser:(NSXMLParser *)parser didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)namespaceURI;
//// sent when the parser first sees a namespace attribute.
//// In the case of the cvslog tag, before the didStartElement:, you'd get one of these with prefix == @"" and namespaceURI == @"http://xml.apple.com/cvslog" (i.e. the default namespace)
//// In the case of the radar:radar tag, before the didStartElement: you'd get one of these with prefix == @"radar" and namespaceURI == @"http://xml.apple.com/radar"
//
//- (void)parser:(NSXMLParser *)parser didEndMappingPrefix:(NSString *)prefix;
//// sent when the namespace prefix in question goes out of scope.


// This returns the string of the characters encountered thus far. You may not necessarily get the longest character run. The parser reserves the right to hand these to the delegate as potentially many calls in a row to -parser:foundCharacters:
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    
}

// The parser reports ignorable whitespace in the same way as characters it's found.
- (void)parser:(NSXMLParser *)parser foundIgnorableWhitespace:(NSString *)whitespaceString {
    
}


//- (void)parser:(NSXMLParser *)parser foundProcessingInstructionWithTarget:(NSString *)target data:(nullable NSString *)data;
// The parser reports a processing instruction to you using this method. In the case above, target == @"xml-stylesheet" and data == @"type='text/css' href='cvslog.css'"

//- (void)parser:(NSXMLParser *)parser foundComment:(NSString *)comment;
// A comment (Text in a <!-- --> block) is reported to the delegate as a single string

// this reports a CDATA block to the delegate as an NSData.
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)CDATABlock {
    
}


//- (nullable NSData *)parser:(NSXMLParser *)parser resolveExternalEntityName:(NSString *)name systemID:(nullable NSString *)systemID;
// this gives the delegate an opportunity to resolve an external entity itself and reply with the resulting data.

// ...and this reports a fatal error to the delegate. The parser will stop parsing.
- (void)parser:(NSXMLParser *)parser parseErrorOccurred:(NSError *)parseError {
    // The file might not even be ours. Keep what we were able to read of it.
    NSLog(@"Could not parse bridgesupport: %@", parseError);
}


//- (void)parser:(NSXMLParser *)parser validationErrorOccurred:(NSError *)validationError;



@end





//
//  fmjsTests.m
//  fmjsTests
//
//  Created by August Mueller on 9/15/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import "FJSSimpleTests.h"
#import "FJSFFI.h"
#import "FJSSymbol.h"
#import "FJSUtil.h"
#import "FJSPrivate.h"
#import <fmjs/FJS.h>
#import <dlfcn.h>

@interface FJSValue (PrivateTestThings)
+ (size_t)countOfLiveInstances;
+ (NSPointerArray*)liveInstancesPointerArray;
@end

@interface FJSRuntime (PrivateTestThings)
- (FJSValue*)evaluateAsModule:(NSString*)script;
@end

@interface FJSNonNativeType : NSObject @end

@implementation FJSNonNativeType /* Doesn't actually have to do anything. */ @end

const NSString *FJSTestConstString = @"HELLO I'M FJSTestConstString";
const int FJSTestConstInt = 74;

NSString *FJSTestExceptionReason = @"this is a test exception";

int FJSSimpleTestsInitHappend;
int FJSSimpleTestsDeallocHappend;
int FJSSimpleTestsMethodCalled;
int FJSTestCGImageRefExampleCounter;

NSArray * FJSReturnArrayOfDictionaries(void);

@interface FJSTestClass : NSObject
@property (assign) int passedInt;
@property (strong) NSString *randomString;
@property (retain) NSMutableArray *testArray;
@property (strong) id randomId;
@end

@interface FJSTestSelectorClass : NSObject
@end

@implementation FJSTestSelectorClass {
    id _emptyIvar;
}

// These all start with the same thing.
- (NSString *)load:(id)a {
    return [NSString stringWithFormat:@"load:%@", a];
}

- (NSString *)load:(id)a from:(id)b {
    return [NSString stringWithFormat:@"load:%@ from:%@", a, b];
}

- (NSString *)load:(id)a from:(id)b into:(id)c {
    return [NSString stringWithFormat:@"load:%@ from:%@ into:%@", a, b, c];
}

- (NSString *)load:(id)a options:(NSDictionary *)options {
    return [NSString stringWithFormat:@"load:%@ options:%@", a, options[@"from"]];
}

- (NSString *)title {
    return @"title";
}

- (NSString *)title:(id)a style:(id)b {
    return [NSString stringWithFormat:@"title:%@ style:%@", a, b];
}

- (NSString *)emptyIvar:(id)a other:(id)b {
    return @"emptyIvar:other:";
}

- (NSString *)numbers:(int)a and:(double)b range:(NSRange)r {
    return [NSString stringWithFormat:@"%d %.1f %@", a, b, NSStringFromRange(r)];
}

- (NSString *)call:(id)a block:(void (^)(void))block {
    return block ? @"has block" : @"no block";
}

- (NSString *)under_score:(NSString *)a {
    return [@"under_score " stringByAppendingString:a];
}

- (NSString *)under_score:(id)a with_more:(id)b {
    return [NSString stringWithFormat:@"under_score:%@ with_more:%@", a, b];
}

- (NSString *)snake_case:(id)a with_more:(id)b {
    return [NSString stringWithFormat:@"snake_case:%@ with_more:%@", a, b];
}

+ (NSString *)class_under:(id)a {
    return [NSString stringWithFormat:@"class_under:%@", a];
}

- (NSString *)under:(id)a score:(id)b {
    return @"wrong method";
}

- (NSString *)joinA:(NSDictionary *)a b:(NSDictionary *)b c:(NSDictionary *)c d:(NSDictionary *)d end:(id)end {
    return [@[a[@"key"], b[@"key"], c[@"key"], d[@"key"]] componentsJoinedByString:@","];
}

@end

@implementation FJSTestClass

- (instancetype)init {
    self = [super init];
    if (self) {
        FJSSimpleTestsInitHappend++;
    }
    
    return self;
}

- (instancetype)initWithPassedInt:(int)i {
    self = [self init];
    if (self) {
        _passedInt = i;
    }
    
    return self;
}

- (oneway void)onewayVoidMethod {
    FJSSimpleTestsMethodCalled++;
}

- (instancetype)newCopyWithPassedInt:(int)i {
    return [[FJSTestClass alloc] initWithPassedInt:i];
}

static int FJSTestImageDataFreedCount;
static void FJSTestImageDataRelease(void *info, const void *data, size_t size) {
    FJSTestImageDataFreedCount++;
    free((void *)data);
}

// Returns +1, like Acorn's newImageRef… methods. Scripts are expected to CGImageRelease it.
- (CGImageRef)newTestImageRef {
    size_t w = 4, h = 4, bytesPerRow = w * 4;
    void *bytes = calloc(bytesPerRow * h, 1);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, bytes, bytesPerRow * h, FJSTestImageDataRelease);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGImageRef img = CGImageCreate(w, h, 8, 32, bytesPerRow, cs, kCGImageAlphaPremultipliedLast, provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(provider);
    return img;
}

+ (instancetype)sharedInstance {
    static FJSTestClass *tc;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tc = [FJSTestClass new];
    });
    return tc;
}

- (void)loadArray {
    
    _testArray = [NSMutableArray array];
    
    [_testArray addObject:@"Item One"];
    [_testArray addObject:@"Item Two"];
    [_testArray addObject:@"Item Three"];
}

- (void)loadArrayWithNonNativeTypes {
    
    _testArray = [NSMutableArray array];
    [_testArray addObject:[FJSNonNativeType new]];
    [_testArray addObject:[FJSNonNativeType new]];
    [_testArray addObject:[FJSNonNativeType new]];
}

- (NSArray*)testArrayPass {
    return _testArray;
}

- (void)testMethod {
    FJSSimpleTestsMethodCalled++;
}

- (BOOL)passArgument:(int)i {
    _passedInt = i;
    return (i == 42);
}

- (BOOL)passMyself:(FJSTestClass*)inception {
    return (inception == self);
}


- (void)passAndPrintString:(NSString*)foo {
    printf("%s\n", [[foo description] UTF8String]);
}

- (long)passAndReturnLongPlusOne:(long)l {
    return l + 1;
}


- (double)addDouble:(double)d float:(float)f {
    return d + f;
}

// This intentionally doesn't do what it says
- (double)float:(float)f addDouble:(double)d {
    return d - f;
}

- (NSString*)joinString:(NSString*)a withString:(NSString*)b {
    return [NSString stringWithFormat:@"%@-%@", a, b];
}

+ (NSString*)classJoinString:(NSString*)a withString:(NSString*)b {
    return [NSString stringWithFormat:@"%@+%@", a, b];
}

// An exact camelCase selector has to win over the collapsed name of exactMatch:wins:
- (NSString*)exactMatchWins {
    return @"exact";
}

- (NSString*)exactMatch:(id)a wins:(id)b {
    return @"collapsed";
}

// These two collapse to the same name (ambiguousName), so neither should be reachable that way.
- (NSString*)ambiguous:(id)a name:(id)b {
    return @"one";
}

- (NSString*)ambiguous:(id)a Name:(id)b {
    return @"two";
}

// An inFJSRuntime: shadow selector gets FJSValues and the runtime, and returns an FJSValue. JavaScript calls it as shadowJoinWith(a, b).
- (FJSValue*)shadowJoin:(FJSValue*)a with:(FJSValue*)b inFJSRuntime:(FJSRuntime*)runtime {
    
    if (![a isKindOfClass:[FJSValue class]] || ![b isKindOfClass:[FJSValue class]] || ![runtime isKindOfClass:[FJSRuntime class]]) {
        return [FJSValue valueWithString:@"wrong argument types" inRuntime:runtime];
    }
    
    return [FJSValue valueWithString:[NSString stringWithFormat:@"%@~%@", [a toObject], [b toObject]] inRuntime:runtime];
}

// Both a plain selector and its inFJSRuntime: shadow, like the underscore form, the shadow one wins.
- (NSString*)preferShadow:(id)a with:(id)b {
    return @"plain";
}

- (FJSValue*)preferShadow:(FJSValue*)a with:(FJSValue*)b inFJSRuntime:(FJSRuntime*)runtime {
    return [FJSValue valueWithString:@"shadow" inRuntime:runtime];
}

- (void)dealloc {
    FJSSimpleTestsDeallocHappend++;
}

+ (void)methodThatTakesAnArgument:(id)whatever {
    // pass.
}

+ (void)throwException {
    @throw [NSException exceptionWithName:NSGenericException reason:FJSTestExceptionReason userInfo:nil];
}

+ (void)testCGImageIs400x400:(CGImageRef)ref {
    
    if (CGSizeEqualToSize(CGSizeMake(400, 400), CGSizeMake(CGImageGetWidth(ref), CGImageGetHeight(ref)))) {
        FJSTestCGImageRefExampleCounter++;
    }
}

- (void)testFunctionToBlock:(void (^)(FJSTestClass *c, int what, id other))block {
    
    block(self, 0, self);
    
}

- (void)testFunctionToBlock:(void (^)(FJSTestClass *c))block argObjDict:(NSDictionary*)d {

    //[self testFunctionToBlock:block];
}

- (CGRect)getRect {
    return CGRectMake(10, 11, 12, 13);
}

- (void)checkRect:(CGRect)r {
    assert(CGRectEqualToRect(r, CGRectMake(10, 11, 12, 13)));
}

- (void)randomSelector:(id)a withArgument:(id)b {
    FMAssert(NO);
}

- (void)callFunction:(id)whatever {
    FMAssert(NO);
}

- (BOOL)doFJSFunction:(FJSValue*)function inRuntime:(FJSRuntime*)runtime withValues:(NSArray<FJSValue*>*)values returning:(FJSValue**)returnValue {
    
    SEL methodSelector = NSSelectorFromString([[function symbol] name]);
    

    if (methodSelector == @selector(randomSelector:withArgument:)) {

        assert([values count] == 2);

        FJSSimpleTestsMethodCalled++;

        *returnValue = [FJSValue valueWithJSValueRef:JSValueMakeNumber([runtime contextRef], 2011) inRuntime:runtime];
        
        return YES;
    }
    
    if (methodSelector == @selector(callFunction:)) {
        
        assert([values count] == 1);
        assert([[values firstObject] isJSFunction]);
        
        *returnValue = [[values firstObject] callWithArguments:@[[FJSValue valueWithJSValueRef:JSValueMakeNumber([runtime contextRef], 3) inRuntime:runtime]]];
        
        return YES;
    }
    
    return NO;
    
}


- (BOOL)hasFJSValueForKeyedSubscript:(NSString *)key inRuntime:(FJSRuntime*)runtime {
    
    return [key isEqualToString:@"testKeyedSubscript"];
}

- (nullable FJSValue*)FJSValueForKeyedSubscript:(NSString *)key inRuntime:(FJSRuntime*)runtime {
    
    if ([key isEqualToString:@"testKeyedSubscript"]) {
        FJSValue *v = [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(@(642)) inRuntime:runtime];
        return v;
    }
    
    return nil;
}

- (BOOL)setFJSValue:(FJSValue*)value forKeyedSubscript:(NSString*)key inRuntime:(FJSRuntime*)runtime {
    
    if ([key isEqualToString:@"testKeyedSubscript"]) {
        return YES;
    }
    
    return NO;
}

+ (void)checkImageIsGood:(CGImageRef)r {
    if (r) {
        FJSTestCGImageRefExampleCounter++;
    }
}

+ (void)checkDictionary:(NSDictionary*)d {
    assert(d);
}

+ (NSInteger)testGetTwelve {
    return 12;
}

+ (BOOL)getInt:(int*)i {
    assert(i);
    *i = 74;
    return YES;
}

+ (BOOL)getError:(NSError *__autoreleasing *)outErr {
    
    FMAssert(!*outErr); // These better be nil coming in.
    
    debug(@"outErr: %p", *outErr);
    debug(@"outErr address: %p", outErr);
    
    *outErr = [NSError errorWithDomain:@"Foo" code:78 userInfo:nil];
    return NO;
}

+ (void)doubleRect:(NSRect*)r {
    
    debug(@"r: %p", r);
    
    r->size.width *= 2;
    r->size.height *= 2;
    r->origin.x *= 2;
    r->origin.y *= 2;
}


@end




// A made up object used for checking what happens when values come back from (or go to) Objective-C in less common ways.
@interface FJSBridgeEdgeCases : NSObject
@property (copy) void (^testBlock)(void);
@property (assign) SEL testSelector;
@end

// Takes over all of its calls, so it should see arguments that couldn't be passed to the real method.
@interface FJSTestCallTaker : NSObject
@property (assign) int callCount;
@property (assign) BOOL throwException;
@end

@implementation FJSTestCallTaker

// The arguments are unretained because ARC would otherwise leak them (in this method) when we throw.
- (BOOL)doFJSFunction:(__unsafe_unretained FJSValue*)function inRuntime:(__unsafe_unretained FJSRuntime*)runtime withValues:(__unsafe_unretained NSArray<FJSValue*>*)values returning:(FJSValue**)returnValue {
    
    if (_throwException) {
        [NSException raise:NSGenericException format:@"doFJSFunction exception"];
    }
    
    _callCount++;
    return YES;
}

- (void)takeRect:(CGRect)r {
}

@end

@implementation FJSBridgeEdgeCases

- (id)createThing {
    return [NSMutableArray array];
}

- (id)objectAtIndexedSubscript:(NSUInteger)idx {
    return [@[@"zero"] objectAtIndex:idx]; // Throws when it's out of bounds.
}

- (NSString*)selectorName:(SEL)selector {
    return selector ? NSStringFromSelector(selector) : @"null";
}

- (NSString*)cString:(const char *)s {
    return s ? [NSString stringWithUTF8String:s] : @"null";
}

- (BOOL)rectIsZero:(CGRect)r {
    return CGRectEqualToRect(r, CGRectZero);
}

- (BOOL)isUnsignedMax:(NSUInteger)i {
    return i == NSUIntegerMax;
}

- (BOOL)returnBool:(BOOL)b {
    return b;
}

- (void*)nullPointer {
    return NULL;
}

- (void)makeError:(NSError *__autoreleasing *)outErr {
    *outErr = [NSError errorWithDomain:[[NSUUID UUID] UUIDString] code:78 userInfo:nil];
}

- (Class)nilClass {
    return Nil;
}

- (BOOL)selectorIsNull:(SEL)selector {
    return selector == NULL;
}

- (int)intPlusOne:(int)i {
    return i + 1;
}

- (double)doublePlusOne:(double)d {
    return d + 1;
}

- (NSString*)overloaded {
    return @"no arguments";
}

- (NSString*)overloaded:(id)a {
    return @"one argument";
}

@end

@implementation FJSSimpleTests


- (void)setUp {
    // Put setup code here. This method is called before the invocation of each test method in the class.
    
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
    
    NSString *FMJSBridgeSupportPath = [[NSBundle bundleForClass:[self class]] pathForResource:@"FJSTests" ofType:@"bridgesupport"];
    FMAssert(FMJSBridgeSupportPath);
    
    [[FJSSymbolManager sharedManager] parseBridgeFileAtPath:FMJSBridgeSupportPath];
    
}

- (void)tearDown {
    // Put teardown code here. This method is called after the invocation of each test method in the class.

    [self checkForValueLeaks];
}

- (void)checkForValueLeaks {
    XCTAssert(![FJSValue countOfLiveInstances], @"Got %ld instances still around", [FJSValue countOfLiveInstances]); // If this fails, make sure you're calling shutdown on all your runtimes.
    
    if ([FJSValue countOfLiveInstances]) {
        
        NSPointerArray *ar = [FJSValue liveInstancesPointerArray];
        
        for (NSUInteger idx = 0; idx < [ar count]; idx++) {
            
            FJSValue *v = [ar pointerAtIndex:idx];
            if (v) {
                debug(@"%@ (Finalized? %d)", v, [v debugFinalizeCalled]);
                debug(@"As object: '%@'", [v toObject]);
                debug(@"Leaked object created at: %@", [v debugStackFromInit]);
            }
        }
        
    }
}

- (void)testObjcMethods {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    XCTAssert([[runtime evaluateScript:@"var c = FJSTestClass.new(); c.passArgument_(42);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"c.passMyself_(c);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"c.passAndReturnLongPlusOne_(42);"] toLongLong] == 43);
    
    FJSValue *df = [runtime evaluateScript:@"c.addDouble_float_(120, 4.5);"];
    
    XCTAssert(df);
    XCTAssert(FJSEqualFloats([df toDouble], 124.5));
    
    FJSValue *value = [runtime evaluateScript:@"c;"];
    
    FJSTestClass *testClass = [value toObject];
    XCTAssert(testClass);
    XCTAssert([testClass isKindOfClass:[FJSTestClass class]]);
    XCTAssert([testClass passedInt] == 42);
    
    // ES6 Support!
    [runtime evaluateScript:@"var n = 'Gus'; c.passAndPrintString_(`Hello ${n}!`);"];
    
    // This however, will not work. We get two arguments that are trying to be passed to passAndPrintString: The first is a js object, the second is the value of n
    // [runtime evaluateScript:@"c.passAndPrintString_`Hello again, ${n}!`;"];
    
    [runtime evaluateScript:@"c = null;"];
    
    [runtime shutdown];
    
    
    
    
}

- (void)testOnewayVoidMethod {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    // "oneway void" is encoded as "Vv", and not "v". This used to crash in -[NSInvocation getReturnValue:].
    FJSSimpleTestsMethodCalled = 0;
    XCTAssert([[runtime evaluateScript:@"FJSTestClass.new().onewayVoidMethod() === undefined;"] toBOOL]);
    XCTAssert(FJSSimpleTestsMethodCalled == 1);
    
    [runtime shutdown];
}

- (void)testCollapsedSelectorNames {

    FJSRuntime *runtime = [[FJSRuntime alloc] init];

    [runtime evaluateScript:@"var c = FJSTestClass.new();"];

    // The underscore form keeps working.
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.joinString_withString_('a', 'b');"] toObject], @"a-b");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.joinString_withString('a', 'b');"] toObject], @"a-b");

    // camelCase form, called twice so the second goes through the cached symbol.
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.joinStringWithString('a', 'b');"] toObject], @"a-b");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.joinStringWithString('c', 'd');"] toObject], @"c-d");

    // Class methods.
    XCTAssertEqualObjects([[runtime evaluateScript:@"FJSTestClass.classJoinStringWithString('a', 'b');"] toObject], @"a+b");

    // Existing multi-part methods.
    XCTAssert(FJSEqualFloats([[runtime evaluateScript:@"c.addDoubleFloat(120, 4.5);"] toDouble], 124.5));
    XCTAssert(FJSEqualFloats([[runtime evaluateScript:@"c.floatAddDouble(4.5, 120);"] toDouble], 115.5));

    // Inherited from a framework class: NSMutableDictionary's setObject:forKey:.
    [runtime evaluateScript:@"var d = NSMutableDictionary.new(); d.setObjectForKey('v', 'k');"];
    XCTAssertEqualObjects([[runtime evaluateScript:@"d.objectForKey('k');"] toObject], @"v");

    // An exact selector wins over a collapsed one.
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.exactMatchWins();"] toObject], @"exact");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.exactMatch_wins_(1, 2);"] toObject], @"collapsed");

    // Two selectors collapse to the same name, so we don't pick one.
    XCTAssert([[runtime evaluateScript:@"typeof c.ambiguousName === 'undefined';"] toBOOL]);
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.ambiguous_name_(1, 2);"] toObject], @"one");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.ambiguous_Name_(1, 2);"] toObject], @"two");

    // inFJSRuntime: shadow selectors.
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.shadowJoin_with('a', 'b');"] toObject], @"a~b");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.shadowJoinWith('a', 'b');"] toObject], @"a~b");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.preferShadow_with(1, 2);"] toObject], @"shadow");
    XCTAssertEqualObjects([[runtime evaluateScript:@"c.preferShadowWith(1, 2);"] toObject], @"shadow");
    
    // Names that aren't methods at all still come back undefined.
    XCTAssert([[runtime evaluateScript:@"typeof c.notAMethodAtAll === 'undefined';"] toBOOL]);

    [runtime evaluateScript:@"c = null; d = null;"];

    [runtime shutdown];
}

- (void)testNSArrayForOfIteration {

    FJSRuntime *runtime = [[FJSRuntime alloc] init];

    runtime[@"arr"] = @[@"a", @"b", @"c"];

    // Symbol.iterator should be present and produce an iterator we can drive manually.
    XCTAssert([[runtime evaluateScript:@"typeof arr[Symbol.iterator] === 'function';"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"typeof arr[Symbol.iterator]().next === 'function';"] toBOOL]);

    // The basic for...of contract.
    FJSValue *concatenated = [runtime evaluateScript:@"var s = ''; for (var x of arr) { s += x; } s;"];
    XCTAssertEqualObjects([concatenated toObject], @"abc");

    // Each call returns a fresh iterator.
    FJSValue *twice = [runtime evaluateScript:
        @"var a = ''; var b = '';"
        @"for (var x of arr) { a += x; }"
        @"for (var y of arr) { b += y; }"
        @"a + ':' + b;"];
    XCTAssertEqualObjects([twice toObject], @"abc:abc");

    // Spread / Array.from also exercise Symbol.iterator.
    FJSValue *spreadJoined = [runtime evaluateScript:@"[...arr].join('-');"];
    XCTAssertEqualObjects([spreadJoined toObject], @"a-b-c");

    // Empty arrays should immediately yield {done: true}.
    runtime[@"empty"] = @[];
    FJSValue *emptyDone = [runtime evaluateScript:@"empty[Symbol.iterator]().next().done;"];
    XCTAssertTrue([emptyDone toBOOL]);

    // Non-array instances stay non-iterable (Symbol.iterator should be undefined).
    runtime[@"str"] = @"hello";
    XCTAssert([[runtime evaluateScript:@"typeof str[Symbol.iterator] === 'undefined';"] toBOOL]);

    [runtime shutdown];
}

- (void)testSymbolLookup {
    
    // Make sure bridge stuff is loaded first.
    [FJSRuntime new];
    
    XCTAssert([FJSSymbol symbolForName:@"CIColorInvert" inObject:nil] != nil); // CIColorInvert isn't public, but it's a subclass of CIFilter that we get handed sometimes.
    XCTAssert([FJSSymbol symbolForName:@"NSString" inObject:nil] != nil);
    XCTAssert([FJSSymbol symbolForName:@"NSMutableString" inObject:nil] != nil);
    
    XCTAssert([FJSSymbol symbolForName:@"filterWithName:" inObject:NSClassFromString(@"CIColorInvert")] != nil); // This isn't! (at least in Foundation.bridgesupport)
    
    // stringWithCString:length: is defined in NSString.
    XCTAssert([FJSSymbol symbolForName:@"stringWithCString:length:" inObject:[NSString class]] != nil); // This is in bridge support on 10.14
    XCTAssert([FJSSymbol symbolForName:@"stringWithCString:length:" inObject:[NSMutableString class]] != nil); // This is in bridge support on 10.14
    XCTAssert([FJSSymbol symbolForName:@"string" inObject:[NSMutableString class]] != nil); // This isn't! (at least in Foundation.bridgesupport)

    
}

- (void)testRuntimeObjectDealoc {
    
    
    FJSSimpleTestsInitHappend = 0;
    FJSSimpleTestsDeallocHappend = 0;
    FJSSimpleTestsMethodCalled = 0;
    
    
    __weak __attribute__((objc_precise_lifetime)) FJSTestClass *weakTestClass;
    
    @autoreleasepool {
        
        FJSRuntime *runtime = [[FJSRuntime alloc] init];
        
        FJSTestClass *testClass = [FJSTestClass new];
        weakTestClass = testClass;
        runtime[@"testClass"] = testClass;
        
        [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
            XCTAssert(stringToPrint);
        }];
        
        [runtime evaluateScript:@"print(testClass);"];
        [runtime evaluateScript:@"testClass.testMethod();"];
        
        // FIXME: Why doesn't the runtime do this automatically when we shut down? Do we have to delete our objects?
        [runtime evaluateScript:@"testClass = null;"];
        
        [runtime shutdown];
        
    }
    
    XCTAssert(!weakTestClass);
    XCTAssert(FJSSimpleTestsMethodCalled == 1);
    XCTAssert(FJSSimpleTestsInitHappend == 1);
    
    XCTAssert(FJSSimpleTestsDeallocHappend == 1, @"Got %d deallocs", FJSSimpleTestsDeallocHappend);
    XCTAssert(![FJSValue countOfLiveInstances], @"Got %ld instances still around", [FJSValue countOfLiveInstances]); // If this fails, make sure you're calling shutdown on all your runtimes.
    
    
    
    // This is the second part mentioned in another comment.
    FJSSimpleTestsInitHappend = 0;
    FJSSimpleTestsDeallocHappend = 0;
    FJSSimpleTestsMethodCalled = 0;
    
    
    @autoreleasepool {
        
        [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
        
        FJSRuntime *runtime = [[FJSRuntime alloc] init];
        
        FJSTestClass *testClass = [FJSTestClass new];
        runtime[@"testClass"] = testClass;
        
        XCTAssert(FJSSimpleTestsInitHappend == 1);
        
        FJSValue *tc = runtime[@"testClass"];
        tc[@"randomId"] = [FJSTestClass new];
        
        XCTAssert(FJSSimpleTestsInitHappend == 2);
        
        weakTestClass = [tc[@"randomId"] toObject];
        XCTAssert([weakTestClass isKindOfClass:[FJSTestClass class]]);
        
        
        FJSTestClass *anotherTestClass = [FJSTestClass new];
        
        XCTAssert(FJSSimpleTestsInitHappend == 3);
        
        runtime[@"anotherTestClass"] = anotherTestClass;
        FJSValue *atc = runtime[@"anotherTestClass"];
        atc[@"randomId"] = [FJSTestClass new];
        
        XCTAssert(FJSSimpleTestsInitHappend == 4);
        
        XCTAssert([[atc[@"randomId"] toObject] isKindOfClass:[FJSTestClass class]]);
        
        // FIXME: Why doesn't the runtime do this automatically when we shut down? Do we have to delete our objects?
        [runtime evaluateScript:@"testClass = null;"];
        [runtime evaluateScript:@"anotherTestClass = null;"];
        
        [runtime garbageCollect];
        
        [runtime shutdown];
    }
    
    XCTAssert(!weakTestClass);
    XCTAssert(FJSSimpleTestsInitHappend == 4);
    XCTAssert(FJSSimpleTestsDeallocHappend == 4, @"Got %d deallocs", FJSSimpleTestsDeallocHappend);
    XCTAssert(![FJSValue countOfLiveInstances], @"Got %ld instances still around", [FJSValue countOfLiveInstances]); // If this fails, make sure you're calling shutdown on all your runtimes.
    
}

- (void)testOwnershipPrefixMethodsDontLeak {
    
    // Methods whose names start with alloc/new/copy/mutableCopy/init return +1; the bridge must balance that or the object leaks.
    
    FJSSimpleTestsInitHappend = 0;
    FJSSimpleTestsDeallocHappend = 0;
    
    __weak __attribute__((objc_precise_lifetime)) FJSTestClass *weakInited;
    __weak __attribute__((objc_precise_lifetime)) FJSTestClass *weakNewed;
    
    @autoreleasepool {
        
        [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
        
        FJSRuntime *runtime = [[FJSRuntime alloc] init];
        
        [runtime evaluateScript:@"var a = FJSTestClass.alloc().initWithPassedInt_(42); var b = a.newCopyWithPassedInt_(43);"];
        
        weakInited = [[runtime evaluateScript:@"a;"] toObject];
        weakNewed  = [[runtime evaluateScript:@"b;"] toObject];
        XCTAssertEqual([weakInited passedInt], 42);
        XCTAssertEqual([weakNewed passedInt], 43);
        XCTAssertEqual(FJSSimpleTestsInitHappend, 2);
        
        [runtime evaluateScript:@"a = null; b = null;"];
        [runtime garbageCollect];
        [runtime shutdown];
    }
    
    XCTAssert(!weakInited, @"initWithPassedInt: result leaked");
    XCTAssert(!weakNewed, @"newCopyWithPassedInt: result leaked");
    XCTAssertEqual(FJSSimpleTestsDeallocHappend, 2);
    XCTAssert(![FJSValue countOfLiveInstances], @"Got %ld instances still around", [FJSValue countOfLiveInstances]);
}

- (void)testNewPrefixedMethodReturningCFTypeIsOwnedByScript {
    
    // A new…/create… method returning a CF type hands its +1 to the script, same as a C Create function does.
    // The script releases it; the bridge's own retain/release pair must stay balanced on top of that.
    
    FJSTestImageDataFreedCount = 0;
    
    @autoreleasepool {
        
        [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
        FJSRuntime *runtime = [[FJSRuntime alloc] init];
        
        __block NSException *caught = nil;
        [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
            caught = exception;
        }];
        
        FJSValue *w = [runtime evaluateScript:@"var tc = FJSTestClass.new(); var img = tc.newTestImageRef(); var w = CGImageGetWidth(img); CGImageRelease(img); img = null; tc = null; w;"];
        XCTAssertEqual([w toLong], 4);
        XCTAssertNil(caught, @"%@", caught);
        
        [runtime garbageCollect];
        [runtime shutdown];
    }
    
    XCTAssertEqual(FJSTestImageDataFreedCount, 1);
}

- (void)testInitAndDealoc {
    FJSSimpleTestsInitHappend = 0;
    FJSSimpleTestsDeallocHappend = 0;
    FJSSimpleTestsMethodCalled = 0;

    int count = 10;
    
    __weak __attribute__((objc_precise_lifetime)) FJSTestClass *testClass;
    
    @autoreleasepool {
        
        FJSRuntime *runtime = [[FJSRuntime alloc] init];
        
        for (int i = 0; i < count; i++) {
            [runtime evaluateScript:@"var c = FJSTestClass.new(); c.testMethod();"];
        }
        
        testClass = [[runtime evaluateScript:@"c;"] toObject];
        XCTAssert(testClass);
        
        [runtime evaluateScript:@"c = null;"];
        XCTAssert(![[runtime evaluateScript:@"c;"] toObject]);
        
//#define USE_PRIVATE_API_FOR_SYNC_GC
#ifdef USE_PRIVATE_API_FOR_SYNC_GC
        // If we wanted to use private APIS, we could do this:
        JSContextRef jsRef = CFRetain([runtime contextRef]);
        JSGlobalContextRef global = JSGlobalContextRetain(JSContextGetGlobalContext(jsRef));
        
        [runtime shutdown];
        
        // We could also define `JS_EXPORT void JSSynchronousGarbageCollectForDebugging(JSContextRef);` instead of using runtime lookups. But this feels a little safer in case JSSynchronousGarbageCollectForDebugging goes away some day.
        void *callAddress = dlsym(RTLD_DEFAULT, "JSSynchronousGarbageCollectForDebugging");
        if (callAddress) {
            void (*jc)(JSContextRef) = (void (*)(JSContextRef))callAddress;
            jc(jsRef);
        }
        
        // Also this for the private APIs:
        CFRelease(jsRef);
        JSGlobalContextRelease(global);
#else
        [runtime shutdown];
#endif
        
        XCTAssert(FJSSimpleTestsMethodCalled == count);
        XCTAssert(FJSSimpleTestsInitHappend == count);
    }
    
    
#ifndef USE_PRIVATE_API_FOR_SYNC_GC
    // I've seen this take over 70 seconds in the past. I'm sure there's something we can do to nudge things along, I just don't know what those are.
    NSTimeInterval startTime = [NSDate timeIntervalSinceReferenceDate];
    while (FJSSimpleTestsDeallocHappend != count) {
        debug(@"%f seconds later… %d of %d dealloced.", [NSDate timeIntervalSinceReferenceDate] - startTime, FJSSimpleTestsDeallocHappend, count);
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]];
        
        if (FJSSimpleTestsDeallocHappend == (count - 1) && testClass) {
            // The __weak ivar release isn't happening. Try compiling with -O
            XCTAssert(NO, @"The release of __weak testClass didn't happen- try compiling with -O");
            testClass = nil;
        }
        
        /*
         
         https://github.com/WebKit/webkit/blob/master/Source/JavaScriptCore/runtime/JSRunLoopTimer.cpp
         
         And FWIW, this is the stack trace
         #0    0x0000000104a1f5c4 in FJS_finalize at /Volumes/srv/Users/gus/Projects/fmjs/fmjs/FJSRuntime.m:627
         #1    0x00007fff549685be in JSC::JSCallbackObject<JSC::JSDestructibleObject>::destroy(JSC::JSCell*) ()
         #2    0x00007fff55349761 in void JSC::MarkedBlock::Handle::specializedSweep<true, (JSC::MarkedBlock::Handle::EmptyMode)0, (JSC::MarkedBlock::Handle::SweepMode)0, (JSC::MarkedBlock::Handle::SweepDestructionMode)1, (JSC::MarkedBlock::Handle::ScribbleMode)0, (JSC::MarkedBlock::Handle::NewlyAllocatedMode)1, (JSC::MarkedBlock::Handle::MarksMode)0, JSC::JSDestructibleObjectDestroyFunc>(JSC::FreeList*, JSC::MarkedBlock::Handle::EmptyMode, JSC::MarkedBlock::Handle::SweepMode, JSC::MarkedBlock::Handle::SweepDestructionMode, JSC::MarkedBlock::Handle::ScribbleMode, JSC::MarkedBlock::Handle::NewlyAllocatedMode, JSC::MarkedBlock::Handle::MarksMode, JSC::JSDestructibleObjectDestroyFunc const&) ()
         #3    0x00007fff55348c3d in void JSC::MarkedBlock::Handle::finishSweepKnowingHeapCellType<JSC::JSDestructibleObjectDestroyFunc>(JSC::FreeList*, JSC::JSDestructibleObjectDestroyFunc const&)::'lambda'()::operator()() const ()
         #4    0x00007fff55330e48 in void JSC::MarkedBlock::Handle::finishSweepKnowingHeapCellType<JSC::JSDestructibleObjectDestroyFunc>(JSC::FreeList*, JSC::JSDestructibleObjectDestroyFunc const&) ()
         #5    0x00007fff55330d0a in JSC::JSDestructibleObjectHeapCellType::finishSweep(JSC::MarkedBlock::Handle&, JSC::FreeList*) ()
         #6    0x00007fff5507da69 in JSC::MarkedBlock::Handle::sweep(JSC::FreeList*) ()
         #7    0x00007fff55072c3c in JSC::IncrementalSweeper::sweepNextBlock() ()
         #8    0x00007fff5485cde8 in JSC::IncrementalSweeper::doWork() ()
         #9    0x00007fff5537e704 in JSC::JSRunLoopTimer::timerDidFireCallback(__CFRunLoopTimer*, void*) ()
         #10    0x00007fff5144fe6d in __CFRUNLOOP_IS_CALLING_OUT_TO_A_TIMER_CALLBACK_FUNCTION__ ()
         #11    0x00007fff5144fa20 in __CFRunLoopDoTimer ()
         #12    0x00007fff5144f560 in __CFRunLoopDoTimers ()
         #13    0x00007fff514307b7 in __CFRunLoopRun ()
         #14    0x00007fff5142fce4 in CFRunLoopRunSpecific ()
         #15    0x00007fff537905da in -[NSRunLoop(NSRunLoop) runMode:beforeDate:] ()
         #16    0x00000001049c8f9a in -[FJSSimpleTests testInitAndDealoc] at /Volumes/srv/Users/gus/Projects/fmjs/fmjsTests/FJSSimpleTests.m:189
         */
    }
#endif
    
    // xctest(30812,0x1000c05c0) malloc: circular parent reference in __decrement_table_slot_refcount
    // Why is the above printing out?
    // https://opensource.apple.com/source/libmalloc/libmalloc-116.30.3/src/stack_logging_disk.c.auto.html
    
    XCTAssert(![FJSValue countOfLiveInstances], @"Got %ld instances still around", [FJSValue countOfLiveInstances]); // If this fails, make sure you're calling shutdown on all your runtimes.
    XCTAssert(!testClass);
    XCTAssert(FJSSimpleTestsMethodCalled == count);
    XCTAssert(FJSSimpleTestsInitHappend == count);
    XCTAssert(FJSSimpleTestsDeallocHappend == count);
    
    if ([FJSValue countOfLiveInstances]) {
        
        NSPointerArray *ar = [FJSValue liveInstancesPointerArray];
        
        for (NSUInteger idx = 0; idx < [ar count]; idx++) {
            
            FJSValue *v = [ar pointerAtIndex:idx];
            if (v) {
                debug(@"v: '%@'", v);
                debug(@"[v toObject]: '%@'", [v toObject]);
                
            }
        }
        
        abort();
    }
    
    
}

- (void)testCoreImageExample {
    
    // Note- when guard malloc is turned on in 10.14, the Apple JPEG decoders trip it up. Hurray.
    
    
    NSString *code = @"\
    var url = NSURL.fileURLWithPath_('/Library/Desktop Pictures/Beach.jpg');\n\
    var img = CIImage.imageWithContentsOfURL_(url)\n\
    var f = CIFilter.filterWithName_('CIColorInvert');\n\
    f.setValue_forKey_(img, kCIInputImageKey);\n\
    var r = f.outputImage();\n\
    r = r.imageByCroppingToRect_(CGRectMake(0, 0, 500, 500));\n\
    r = r.imageByApplyingTransform_(CGAffineTransformMakeScale(.5, .5));\n\
    checkImage(r);";
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"checkImage"] = ^(CIImage *img) {
        XCTAssert([img extent].size.width == 250, @"Got %f", [img extent].size.width);
        XCTAssert([img extent].size.height == 250, @"Got %f", [img extent].size.height);
    };
    
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
    }];
    
    [runtime evaluateScript:code];

    FJSValue *img = runtime[@"img"];
    XCTAssert(img);
    
    // FIXME: This sucks! Why do we have to nil out our variables to get JSC to call finalize on our objects? We don't need to do this in a cocoa app, which has runloops all set up :/"
    [runtime evaluateScript:@"url = null; img = null; f = null; r = null; tiff = null;"];
    
    [runtime shutdown];
    
    XCTAssert([img debugFinalizeCalled]);
    
    
}

- (void)testCoreImageExample2 {
    
    @autoreleasepool {
        
        // This is currently failing because of the use of unprotectContextRef. Which is a bummer. We're going to have to figure that one out.
        
        NSString *code = @"\
        \n\
        var center = CIVector.vectorWithX_Y_(100, 100);\n\
        var filterParams = { inputWidth: 5, inputSharpness: .5, inputCenter: center, }\n\
        var url = NSURL.fileURLWithPath_('/Library/Desktop Pictures/Beach.jpg');\n\
        var image = CIImage.imageWithContentsOfURL_(url)\n\
        image = image.imageByApplyingFilter_withInputParameters_('CICircularScreen', filterParams);\n\
        image = image.imageByCroppingToRect_(CGRectMake(0, 0, 200, 200));\n\
        checkImage(image);\n\
        //var tiff = image.TIFFRepresentation();\n\
        //tiff.writeToFile_atomically_('/tmp/foo2.tiff', true);\n\
        //NSWorkspace.sharedWorkspace().openFile_('/tmp/foo2.tiff');";
        
        
        FJSRuntime *runtime = [FJSRuntime new];
        
        
        runtime[@"checkImage"] = ^(CIImage *img) {
            XCTAssert([img extent].size.width == 200, @"Got %f", [img extent].size.width);
            XCTAssert([img extent].size.height == 200, @"Got %f", [img extent].size.height);
        };
        
        [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
            debug(@"exception: '%@'", exception);
            XCTAssert(NO);
        }];
        
        [runtime evaluateScript:code];
        // This is kind of Bs. What if we do a runloop?
        [runtime evaluateScript:@"center = null; filterParams.filterParams = null; filterParams = null; url = null; image = null; tiff = null;"];
        [runtime shutdown];
        
    }
    
    
}




- (void)testCoreImageExample3 {
    
    
    NSString *code = @"\
    var url = NSURL.fileURLWithPath_('/Library/Desktop Pictures/Beach.jpg');\n\
    var img = CIImage.imageWithContentsOfURL_(url)\n\
    var f = CIFilter.filterWithName('CIComicEffect');\n\
    f['inputImage'] = img; // Test auto kvc lookup. \n\
    var r = f.outputImage();\n\
    checkImage(r);\n\
    checkImage(f['inputImage'])\n\
    ";
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"checkImage"] = ^(CIImage *img) {
        XCTAssert(img != nil);
    };
    
    [runtime evaluateScript:code];
    
    FJSValue *img = runtime[@"img"];
    XCTAssert(img);
    
    // FIXME: This sucks! Why do we have to nil out our variables to get JSC to call finalize on our objects? We don't need to do this in a cocoa app, which has runloops all set up :/"
    [runtime evaluateScript:@"url = null; img = null; f = null; r = null;"];
    
    [runtime shutdown];
    
    XCTAssert([img debugFinalizeCalled]);
    
    
}





- (void)testDumbImportThings {
    // Both these work.
    //NSString *code = @"var _ = function(){ var a = {name: 'Gus'};  return a; }(); _;";
    NSString *code = @"(function(){ var a = {name: 'Gus'};  return a; }())";
    
    FJSRuntime *runtime = [FJSRuntime new];
    FJSValue *v = [runtime evaluateScript:code];
    
    runtime[@"what"] = v;
    
    runtime[@"funk"] = ^(NSString*s) {
        
        XCTAssert([s isEqualToString:@"Gus"]);
        
    };
    
    [runtime evaluateScript:@"funk(what.name);"];
    
}

- (void)testSimpleModuleRequire {
    
    NSString *modulePath = [[NSBundle bundleForClass:[self class]] pathForResource:@"FJSTestModule" ofType:@"js"];
    FMAssert(modulePath);

    modulePath = [modulePath stringByDeletingPathExtension];
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
    }];
    
    __block BOOL functionCalled = NO;
    runtime[@"testFunction"] = ^{
        functionCalled = YES;
    };
    
    FJSValue *functionBlock = runtime[@"testFunction"];
    
    XCTAssert(functionBlock);
    
    [runtime evaluateScript:[NSString stringWithFormat:@"var r = require('%@');", modulePath]];
    
    [runtime evaluateScript:@"r.callTestFunc();"];
    
    FJSValue *v = [runtime evaluateScript:@"r.callInc()"];
    XCTAssert([v toInt] == 1);
    
    v = [runtime evaluateScript:@"r.callInc()"];
    XCTAssert([v toInt] == 2);
    
    [runtime evaluateScript:[NSString stringWithFormat:@"r = require('%@');", modulePath]];
    
    v = [runtime evaluateScript:@"r.callInc()"];
    XCTAssert([v toInt] == 3, @"Got %d", [v toInt]);
    
    
    FJSValue *rModule = runtime[@"r"];
    XCTAssert(rModule);
    
    FJSValue *callIncFunction = rModule[@"callInc"];
    XCTAssert(callIncFunction);
    
    v = [rModule invokeMethodNamed:@"callInc" withArguments:nil];
    XCTAssert([v toInt] == 4, @"Got %d", [v toInt]);
    
    
    FJSValue *subModule = rModule[@"subMod"];
    XCTAssert(![subModule isUndefined]);
    v = [subModule invokeMethodNamed:@"returnTwelve" withArguments:nil];
    XCTAssert([v toInt] == 12, @"Got %d", [v toInt]);
    
    [runtime shutdown];
    
    XCTAssert(functionCalled);
    
}



- (void)xtestCoreImageExampleInAutoreleasePool {
    
    // Note- when guard malloc is turned on in 10.14, the Apple JPEG decoders trip it up. Hurray.
    
    NSString *code = @"\
    function doCI(idx) {\n\
        print('…………');\n\
        var url = NSURL.fileURLWithPath_('/System/Library/Desktop Pictures/Yosemite.jpg');\n\
        var img = CIImage.imageWithContentsOfURL_(url)\n\
        var f = CIFilter.filterWithName_('CIColorInvert');\n\
        f.setValue_forKey_(img, kCIInputImageKey);\n\
        var r = f.outputImage();\n\
        r = r.imageByCroppingToRect_(CGRectMake(0, 0, 500, 500));\n\
        r = r.imageByApplyingTransform_(CGAffineTransformMakeScale(.5, .5));\n\
        var tiff = r.TIFFRepresentation();\n\
        var file = '/tmp/foo' + idx + '.tiff';\n\
        print(file);\n\
        tiff.writeToFile_atomically_(file, true)\n\
        NSWorkspace.sharedWorkspace().openFile_(file);\n\
    }";
    
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime evaluateScript:code];
    
    for  (int i = 0; i < 10; i++) @autoreleasepool {
        [runtime callFunctionNamed:@"doCI" withArguments:@[@(i)]];
    }
    
}

- (void)testPropertyAccesInBitmapImageRep {
    
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithData:[NSData dataWithContentsOfFile:@"/Library/Desktop Pictures/Beach.jpg"]];
    
    XCTAssert(r, @"Can't find /System/Library/Desktop Pictures/Yosemite.jpg");
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"br"] = r;
    
    size_t w = [[runtime evaluateScript:@"br.pixelsWide()"] toLong];
    
    XCTAssert(w == 5120);
    
}

- (void)testReentrantCrash {
    
    // If you want to test crashes on reentrantcy (is that a word?) uncomment these:
    //    FJSRuntime *runtime = [FJSRuntime new];
    //    [runtime setRuntimeObject:runtime withName:@"rt"];
    //    [runtime evaluateScript:@"print(rt);"];
    //    [runtime evaluateScript:@"rt.evaluateScript_('please crash');"];
    
}

- (void)testExceptionHandler {
    
    __block NSException *lastException;
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        lastException = exception;
        XCTAssert(rt == runtime);
    }];
    
    [runtime evaluateScript:@"var i = 0;"];
    XCTAssert(!lastException);
    
    [runtime evaluateScript:@"blh blahfd _ ++ fsjdl; !!"];
    XCTAssert(lastException);
    
    lastException = nil;
    [runtime evaluateScript:@"FJSTestClass.throwException();"];
    XCTAssert(lastException);
    XCTAssert([[lastException reason] isEqualToString:FJSTestExceptionReason]);
    
    lastException = nil;
    [runtime evaluateScript:@"FJSThrowException();"];
    XCTAssert(lastException);
    XCTAssert([[lastException reason] isEqualToString:FJSTestExceptionReason]);
    
    
    lastException = nil;
    [runtime evaluateScript:@"FJSTestClass.methodThatTakesAnArgument_();"];
    XCTAssert(lastException);
    
    lastException = nil;
    [runtime evaluateScript:@"FJSTestReturnPassedObject();"];
    XCTAssert(lastException);
    
    
    [runtime shutdown];
}

- (void)testPrintHandler {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    __block NSString *lastString = nil;
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        lastString = stringToPrint;
    }];
    
    [runtime evaluateScript:@"print('Hello, FMJS');"];
    
    XCTAssert([lastString isEqualToString:@"Hello, FMJS"]);
    
    // TODO: How can we make the print happen outside this thread?
    [runtime evaluateScript:@"print('Hello again!');"];
    
    XCTAssert([lastString isEqualToString:@"Hello again!"]);
    
    [runtime shutdown];
}

- (void)testFunctionToBlock {
    
    // FJSTraceFunctionCalls = YES;
    
    FJSTestClass *testClass = [FJSTestClass new];
    FJSSymbol *symbol = [FJSSymbol symbolForName:@"testFunctionToBlock" inObject:testClass];
    XCTAssert(symbol);
    
    XCTAssert([[[[symbol arguments] firstObject] runtimeType] isEqualToString:@"@?"]);
    
    
    FJSSymbol *otherSym = [FJSSymbol symbolForName:@"testFunctionToBlock_argObjDict" inObject:testClass];
    XCTAssert(otherSym);
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
        caught = exception;
    }];
    
    runtime[@"testClass"] = testClass;
    [runtime evaluateScript:@"testClass.testFunctionToBlock(function(tc) { tc.passedInt = 17; })"];
    
    XCTAssertNil(caught);
    XCTAssert(testClass.passedInt == 17);
    
    // There's nothing in the bridgesupport for this one, so we don't know what the block takes.
    [runtime evaluateScript:@"testClass.testFunctionToBlock_argObjDict(function(tc) { }, null)"];
    XCTAssert([[caught reason] containsString:@"bridgesupport"], @"%@", caught);
    
    [runtime shutdown];
}


- (void)testCallFunctionNamed {
    
    FJSRuntime *runtime = [FJSRuntime new];
    __block NSString *lastString = nil;
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        lastString = stringToPrint;
    }];
    
    [runtime evaluateScript:@"function printSomething(s) { print(s); };"];
    
    XCTAssert([runtime hasFunctionNamed:@"printSomething"]);
    
    // TODO: How can we make the print happen outside this thread?
    [runtime callFunctionNamed:@"printSomething" withArguments:@[@"Hello function!"]];
    
    XCTAssert([lastString isEqualToString:@"Hello function!"]);
    
    [runtime shutdown];
    
}

- (void)testExample {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        // pass.
    }];
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNSStringClass(NSString.class());"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassCCharM(FJSTestAddSignedChar('l'));"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassUnsignedCCharM(FJSTestAddUnsignedChar('l'));"] toBOOL]);
    
    [runtime evaluateScript:@"print(FJSMethodStringStringArgStringReturn('Hello', 'World'))"];
    
    XCTAssert([[[runtime evaluateScript:@"FJSMethodStringStringArgStringReturn('Hello', 'World');"] toObject] isEqualToString:@"Hello.World"]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNegativeBOOL(FJSMethodNegateBOOL(true));"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassPositiveBOOL(FJSMethodNegateBOOL(false));"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNegativeBOOL(false);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassPositiveBOOL(true);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassFloat123(123);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassDouble123(123);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassDataUsingEncodingAllowLossyConversionSelectorAndCharM('dataUsingEncoding:allowLossyConversion:', 'm');"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassDataUsingEncodingAllowLossyConversionSelector('dataUsingEncoding:allowLossyConversion:');"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassSignedLongNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassUnsignedLongNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassSignedLongLongNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassUnsignedLongLongNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassSignedShortNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassUnsignedShortNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassCCharM('m');"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassUnsignedCCharM('m');"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassSignedIntNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassUnsignedIntNumber3(3);"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"NSNull.null() != null;"] toBOOL]); // NSNull is still an object.
    
    XCTAssert([[runtime evaluateScript:@"FJSTestReturnNil() == undefined;"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSTestPassNil(null);"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"FJSTestPassNil(undefined);"] toBOOL]);
    
    [runtime evaluateScript:@"var c = FJSSimpleTests.new(); FJSAssertObject(c); FJSAssert(c != null); c = null;"];
    
    [runtime evaluateScript:@"print('Hello?');"];
    [runtime evaluateScript:@"print(FJSMethodReturnNSDictionary());"];
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodCheckNSDictionary(FJSMethodReturnNSDictionary());"] toBOOL]);
    
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNSNumber3(3);"] toBOOL]);
    
    XCTAssert([[[runtime evaluateScript:@"kCIInputImageKey;"] toObject] isEqualToString:@"inputImage"]);
    
    // Enum
    XCTAssert([[runtime evaluateScript:@"NSASCIIStringEncoding;"] toLong] == NSASCIIStringEncoding);
    
    // Const double.
    XCTAssert(FJSEqualFloats([[runtime evaluateScript:@"NSAppKitVersionNumber;"] toDouble], NSAppKitVersionNumber));
    
    XCTAssert([[runtime evaluateScript:@"FJSTestConstString;"] pointer] == (__bridge void *)(FJSTestConstString));
    
    XCTAssert([[runtime evaluateScript:@"FJSTestConstInt;"] toLong] == FJSTestConstInt);
    
    [runtime shutdown];
    
}

- (void)testFunctionLookup {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    NSString *funk = @"function foof() { print('Hello, world')}";
    
    [runtime evaluateScript:funk];
    
    XCTAssert([runtime hasFunctionNamed:@"foof"]);
    
    FJSValue *f = runtime[@"foof"];
    
    XCTAssert(f);
    XCTAssert([[f toObject] isEqualToString:funk]);
    
    [runtime shutdown];
}

- (void)testMakeFunction {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        // pass
    }];
    
    JSStringRef functionName = JSStringCreateWithCFString((__bridge CFStringRef)@"__runtimeFunction");
    JSStringRef functionBody = JSStringCreateWithCFString((__bridge CFStringRef)@"{print('Hello from func'); FJSMethodPleasePassSignedShortNumber3(3); return 12;}");
    JSValueRef exception = nil;
    JSObjectRef jsFunction = JSObjectMakeFunction([runtime contextRef], nil, 0, nil, functionBody, nil, 0, &exception);
    [runtime reportPossibleJSException:exception];
    
    JSStringRelease(functionName);
    JSStringRelease(functionBody);
    
    FMAssert(jsFunction);
    
    JSValueRef jsFunctionReturnValue = JSObjectCallAsFunction([runtime contextRef], jsFunction, NULL, 0, nil, &exception);
    XCTAssert(JSValueIsNumber([runtime contextRef], jsFunctionReturnValue));
    
    XCTAssert(FJSEqualFloats(JSValueToNumber([runtime contextRef], jsFunctionReturnValue, NULL), 12));
    
    [runtime reportPossibleJSException:exception];
    
    // FIXME: report the exception.
    
    
    
}

- (void)testPrintBlockHangingAround {
    /*
     This test was because of an autorelease problem with setRuntimeObject:withName:
     It was fixed, but hey let's keep this around anyway.
     */
    
    @autoreleasepool {
        
        FJSRuntime *runtime = [FJSRuntime new];
        
        [runtime shutdown];
    }
    
    XCTAssert(![FJSValue countOfLiveInstances], @"Still have %ld live instances.", [FJSValue countOfLiveInstances]);
    
    if ([FJSValue countOfLiveInstances]) {
        
        NSPointerArray *ar = [FJSValue liveInstancesPointerArray];
        
        for (NSUInteger idx = 0; idx < [ar count]; idx++) {
            
            FJSValue *v = [ar pointerAtIndex:idx];
            if (v) {
                debug(@"v: '%@'", v);
            }
        }
        
        
    }
}

- (void)testBlock {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        // pass.
    }];
    
    __block int foo = 0;
    __block BOOL calledFunk = NO;
    
    runtime[@"funk"] = ^{
        foo++;
        calledFunk = YES;
    };
    [runtime evaluateScript:@"funk();"];
    
    
    XCTAssert(calledFunk);
    XCTAssert(foo == 1);
    
    runtime[@"funkItUp"] = ^(NSString *what) {
        foo++;
        calledFunk = [what isEqualToString:@"funky"];
    };
    
    [runtime evaluateScript:@"funkItUp('funky');"];
    
    
    XCTAssert(calledFunk);
    XCTAssert(foo == 2);
    
    
    runtime[@"whatWhat"] = ^(NSUInteger un, NSInteger sn, double dub) {
        foo++;
        XCTAssert(un == 3);
        XCTAssert(sn == -1);
        XCTAssert(FJSEqualFloats(dub, 123.45));
    };
    
    [runtime evaluateScript:@"whatWhat(3, -1, 123.45);"];
    
    XCTAssert(foo == 3);
    
    [runtime evaluateScript:@"var y = {name:'me'}; function foof() { print('Hello, world')}; y.f = foof; print(y)"];
    
    [runtime shutdown];
}

- (void)testRandomCrasher1 {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        // pass
    }];
    
    [runtime evaluateScript:@"var x = {name:'a'}; print(x); var y = {name:'me'}; function foof() { print('Hello, world')}; y.f = foof; print(y);"];
    
    [runtime shutdown];
}

- (void)testDictionaryAccess {
    
    NSDictionary *d = @{@"a": @(123.0), @"b": @"FMJSYo"};
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"d"] = d;
    
    FJSValue *v = [runtime evaluateScript:@"d.a + 1"];
    
    XCTAssert([v toLong] == 124, "Got %ld", [v toLong]);
    
    v = [runtime evaluateScript:@"d.objectForKey_('b');"];
    XCTAssert([[v toObject] isEqualToString:@"FMJSYo"], "Got %@", [v toObject]);
    
    [runtime shutdown];
}

- (void)testPropertyAccess {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *d = [runtime evaluateScript:@"d = {a: 123, bart: 'bart'}"];
    
    FJSValue *a = d[@"a"];
    XCTAssert([a toLong] == 123, "Got %ld", [a toLong]);
    
    XCTAssert([d[@"noProp"] isUndefined]);
    
    
    NSUUID *uuid = [NSUUID UUID];
    d[@"uuid"] = uuid;
    
    FJSValue *jsuuid = d[@"uuid"];
    NSUUID *ruuid = [jsuuid toObject];
    
    XCTAssert(ruuid == uuid, @"Got %@", ruuid);
    
    //[jsuuid unprotect];
    
    d[@"uuid"] = nil;
    
    XCTAssert([d[@"uuid"] isUndefined]);
    
    [runtime shutdown];
    
    
    
    // Just checking to see what JSContext does, so we can match it.
    JSContext *ctx = [JSContext new];
    JSValue *jsv = [ctx evaluateScript:@"d = {a: 1234, bart: 'bart'}"];
    JSValue *jsa = jsv[@"a"];
    XCTAssert([jsa toInt32] == 1234, "Got %d", [jsa toInt32]);
    XCTAssert([jsv[@"noProp"] isUndefined]);
    
    FJSTestClass *c = [FJSTestClass new];
    ctx[@"d"][@"testClass"] = c;
    
    JSValue *jsc = [ctx evaluateScript:@"c = d.testClass; c;"];
    
    XCTAssert([jsc toObject] == c);
    
    debug(@"%@", [ctx evaluateScript:@"c.foo"]);
}


- (void)testArrayAccess {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"a"] = @[@(7), @(65), @(72), @(84), @"Hello"];
    
    FJSValue *v = [runtime evaluateScript:@"a[0];"];
    XCTAssert([v toLong] == 7, "Got %ld", [v toLong]);
    
    v = [runtime evaluateScript:@"a[1];"];
    XCTAssert([v toLong] == 65, "Got %ld", [v toLong]);
    
    v = [runtime evaluateScript:@"a[2];"];
    XCTAssert([v toLong] == 72, "Got %ld", [v toLong]);
    
    v = [runtime evaluateScript:@"a[3] + 1;"];
    XCTAssert([v toLong] == 85, "Got %ld", [v toLong]);
    
    v = [runtime evaluateScript:@"a[4];"];
    XCTAssert([[v toObject] isEqualToString:@"Hello"], "Got %@", [v toObject]);
    
    v = [runtime evaluateScript:@"a.objectAtIndex_(1);"];
    XCTAssert([v toLong] == 65, "Got %ld", [v toLong]);
    
    [runtime shutdown];
}

- (void)testCStringArgumentsAndReturnValues {
    
    // const char * shows up as 'r*' in method signatures; the bridge needs to handle both the qualifier and the char* itself.
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        caught = exception;
    }];
    
    FJSValue *v = [runtime evaluateScript:@"NSString.stringWithUTF8String_('hello there');"];
    XCTAssertNil(caught, @"%@", caught);
    XCTAssertEqualObjects([v toObject], @"hello there");
    
    v = [runtime evaluateScript:@"NSString.stringWithString_('abc').UTF8String();"];
    XCTAssertNil(caught, @"%@", caught);
    XCTAssertEqualObjects([v toObject], @"abc");
    XCTAssert([[runtime evaluateScript:@"typeof NSString.stringWithString_('abc').UTF8String() === 'string';"] toBOOL]);
    
    // Round trip through a JS string operation, so the returned char* really became a JS string.
    v = [runtime evaluateScript:@"NSString.stringWithString_('abc').UTF8String() + 'def';"];
    XCTAssertEqualObjects([v toObject], @"abcdef");
    
    [runtime shutdown];
}

- (void)testPassingClassAsArgument {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        caught = exception;
    }];
    
    // A Class where a Class (#) is expected.
    XCTAssertTrue([[runtime evaluateScript:@"NSString.stringWithString_('x').isKindOfClass_(NSString);"] toBOOL]);
    XCTAssertNil(caught, @"%@", caught);
    XCTAssertFalse([[runtime evaluateScript:@"NSString.stringWithString_('x').isKindOfClass_(NSArray);"] toBOOL]);
    XCTAssertNil(caught, @"%@", caught);
    
    // A Class where an object (@) is expected, since a Class is an object too.
    XCTAssertEqual([[runtime evaluateScript:@"NSArray.arrayWithObject_(NSString).count();"] toLong], 1);
    XCTAssertNil(caught, @"%@", caught);
    // Wrapper identity isn't preserved, so compare by name rather than ===.
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSArray.arrayWithObject_(NSString).objectAtIndex_(0).className();"] toObject], @"NSString");
    XCTAssertTrue([[runtime evaluateScript:@"NSArray.arrayWithObject_(NSString).objectAtIndex_(0).isEqual_(NSString);"] toBOOL]);
    XCTAssertNil(caught, @"%@", caught);
    
    [runtime shutdown];
}

- (void)testNSNotFoundValue {
    
    // Apple's Foundation.bridgesupport clamps NSNotFound to -1, which breaks the `location == NSNotFound` idiom.
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    XCTAssertEqual([[runtime evaluateScript:@"NSNotFound;"] toDouble], (double)NSNotFound);
    XCTAssertTrue([[runtime evaluateScript:@"NSString.stringWithString_('hello').rangeOfString_('zz').location == NSNotFound;"] toBOOL]);
    XCTAssertFalse([[runtime evaluateScript:@"NSString.stringWithString_('hello').rangeOfString_('ll').location == NSNotFound;"] toBOOL]);
    XCTAssertEqual([[runtime evaluateScript:@"NSAnyEventMask;"] toDouble], (double)NSUIntegerMax);
    
    // Ones that really are -1 need to stay that way.
    XCTAssertEqual([[runtime evaluateScript:@"NSOrderedAscending;"] toLong], -1);
    
    [runtime shutdown];
}

- (void)testInstanceOf {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        caught = exception;
    }];
    
    XCTAssertTrue([[runtime evaluateScript:@"NSString.stringWithString_('x') instanceof NSString;"] toBOOL]);
    XCTAssertTrue([[runtime evaluateScript:@"NSString.stringWithString_('x') instanceof NSObject;"] toBOOL]);
    XCTAssertFalse([[runtime evaluateScript:@"NSString.stringWithString_('x') instanceof NSArray;"] toBOOL]);
    XCTAssertFalse([[runtime evaluateScript:@"'plain js string' instanceof NSString;"] toBOOL]);
    XCTAssertFalse([[runtime evaluateScript:@"({}) instanceof NSString;"] toBOOL]);
    XCTAssertFalse([[runtime evaluateScript:@"NSString instanceof NSString;"] toBOOL]);
    XCTAssertNil(caught, @"%@", caught);
    
    // Asking a class about a property it doesn't have is a normal question, not an error.
    XCTAssertFalse([[runtime evaluateScript:@"'nopeNotAThing' in NSString;"] toBOOL]);
    XCTAssertTrue([[runtime evaluateScript:@"'stringWithString:' in NSString;"] toBOOL]);
    XCTAssertNil(caught, @"%@", caught);
    
    [runtime shutdown];
}

- (void)testToStringIsCallable {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        caught = exception;
    }];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSString.stringWithString_('abc').toString();"] toObject], @"abc");
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSNumber.numberWithInt_(42).toString();"] toObject], @"42");
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSMakeRect(1, 2, 3, 4).toString();"] toObject], @"{{1, 2}, {3, 4}}");
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSString.toString();"] toObject], @"NSString");
    XCTAssertEqualObjects([[runtime evaluateScript:@"`${NSString.stringWithString_('tpl')}`;"] toObject], @"tpl");
    XCTAssertNil(caught, @"%@", caught);
    
    [runtime shutdown];
}

- (void)testRuntimeExceptionsCarryLocation {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        caught = exception;
    }];
    
    [runtime evaluateScript:@"var x = 1;\nvar y = 2;\nnope();\n" withSourceURL:[NSURL fileURLWithPath:@"/tmp/whatever.js"]];
    
    XCTAssertNotNil(caught);
    XCTAssertTrue([[caught reason] containsString:@"nope"], @"%@", [caught reason]);
    XCTAssertEqualObjects([[caught userInfo] objectForKey:@"line"], @"3");
    XCTAssertNotNil([[caught userInfo] objectForKey:@"column"]);
    XCTAssertTrue([[[caught userInfo] objectForKey:@"sourceURL"] hasSuffix:@"whatever.js"], @"%@", [caught userInfo]);
    XCTAssertNotNil([[caught userInfo] objectForKey:@"stack"]);
    
    // Thrown values that aren't Error objects still get reported.
    caught = nil;
    [runtime evaluateScript:@"throw 'just a string';"];
    XCTAssertEqualObjects([caught reason], @"just a string");
    
    [runtime shutdown];
}

- (void)testStringToNumber {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *v = [runtime evaluateScript:@"'Hello'"];
    
    XCTAssert([[v toObject] isEqualToString:@"Hello"], @"Got %@", [v toObject]);
    
    // FIXME: What should we do in this case? Right now we get a nan.
    // XCTAssert([v toLong] == 0, "Got %ld", [v toLong]);
    
    [runtime shutdown];
}

- (void)testSetProperty {
    
    @autoreleasepool {
        
        FJSRuntime *runtime = [[FJSRuntime alloc] init];
        
        XCTAssert([runtime evaluateScript:@"var c = FJSTestClass.new(); c.randomString = 'FM';"]);
        
        FJSValue *f = runtime[@"c"];
        XCTAssert(f);
        
        FJSTestClass *c = [f toObject];
        XCTAssert([c isKindOfClass:[FJSTestClass class]]);
        
        XCTAssert([[c randomString] isEqualToString:@"FM"]);
        
        [runtime evaluateScript:@"c = null"]; // So checkForValueLeaks passes.
        
        [runtime shutdown];
    }
    
    [self checkForValueLeaks];
    
}

- (void)testArraySubscript {
    
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    NSMutableArray *ar = [NSMutableArray array];
    
    runtime[@"ar"] = ar;
    
    XCTAssert([runtime evaluateScript:@"ar[0] = 'Hi!';"]);
    
    XCTAssert([ar count] == 1);
    XCTAssert([[ar objectAtIndex:0] isEqualToString:@"Hi!"]);
    
    XCTAssert([runtime evaluateScript:@"ar[0] = 'Hello?';"]);
    XCTAssert([[ar objectAtIndex:0] isEqualToString:@"Hello?"]);
    
    FJSTestClass *c = [FJSTestClass new];
    [c loadArray];
    
    
    runtime[@"testClass"] = c;
    FJSValue *first = [runtime evaluateScript:@"testClass.testArray()[0];"];
    XCTAssert([[first toObject] isEqualToString:@"Item One"], @"Expected 'Item One' got %@ instead", [first toObject]);
    
    [c loadArrayWithNonNativeTypes];
    first = [runtime evaluateScript:@"testClass.testArray()[0];"];
    XCTAssert([[first toObject] isKindOfClass:[FJSNonNativeType class]]);
    
    
    [runtime shutdown];
    
    
}

- (void)testMissingUnderscoreMethod {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    XCTAssert([runtime evaluateScript:@"var c = NSString.stringWithString('FJS Missing Underscore');"]);
    
    FJSValue *f = runtime[@"c"];
    XCTAssert(f);
    
    NSString *c = [f toObject];
    XCTAssert([c isEqualToString:@"FJS Missing Underscore"]);
    
    #pragma message "FIXME: Why do we need to do this now?"
    [runtime evaluateScript:@"c = null;"];
    
    FJSValue *u = [runtime evaluateScript:@"NSURL.URLWithString('https://flyingmeat.com').URLByAppendingPathComponent('acorn');"];
    XCTAssert(u);
    
    NSURL *url = [u toObject];
    XCTAssert([url isKindOfClass:[NSURL class]]);
    
    XCTAssert([[url absoluteString] isEqualToString:@"https://flyingmeat.com/acorn"]);
    
    [runtime shutdown];
}

- (void)testRectCheckTestThing {
    
    NSString *code = @"var c = FJSTestClass.new()\n"
    "var r = c.getRect()\n"
    "c.checkRect(r);\n"
    "r = null; c = null;\n";
    
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime evaluateScript:code];
    
    
    [runtime shutdown];
}

- (void)testStringConversion {
    
    NSString *s = [NSString stringWithFormat:@"%@yum", self];
    
    __block NSString *printedString;
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        printedString = stringToPrint;
        debug(@"printedString: '%@'", printedString);
    }];
    
    runtime[@"foo"] = self;
    
    [runtime evaluateScript:@"print(foo + 'yum');"];
    
    XCTAssert(printedString);
    XCTAssert([printedString isEqualToString:s], @"Got: %@", printedString);
    
    #pragma message "FIXME: What do we do with rects where instances are expected?"
//    [runtime evaluateScript:@"printjsv(CGRectMake(1, 2, 3, 4));"];
//    XCTAssert(printedString);
//    XCTAssert([printedString isEqualToString:@"1"], @"Got: %@", printedString);
    
    [runtime shutdown];
}

- (void)testProtect {
    
    
    size_t startInits = FJSSimpleTestsInitHappend;
    size_t startDeallocs = FJSSimpleTestsDeallocHappend;
    
    
    @autoreleasepool {
        
        FJSRuntime *runtime = [FJSRuntime new];
        
        [runtime evaluateScript:@"var c = FJSTestClass.new();"];
        
        __attribute__((objc_precise_lifetime))
        FJSValue *v = runtime[@"c"];
        
        XCTAssert(v);
        
        XCTAssert(FJSSimpleTestsInitHappend == (startInits + 1));
        
        [v protect];
        [v protect];
        [v unprotect];
        [v protect];
        
        [runtime evaluateScript:@"c = null;"];
        
        
        XCTAssert(FJSSimpleTestsDeallocHappend == startDeallocs);
        
        XCTAssert([[v valueForKey:@"protectCount"] integerValue] == 2);
        
        [v unprotect];
        
        XCTAssert([[v valueForKey:@"protectCount"] integerValue] == 1);
        
        [v unprotect];
        
        [runtime shutdown];
        
        v = nil;
        
    }
    
    XCTAssert(FJSSimpleTestsDeallocHappend == startDeallocs + 1);
}

- (void)testImageIOLookup { // Currently failing.
    
    [FJSRuntime loadFrameworkAtPath:@"/System/Library/Frameworks/ImageIO.framework"];
    
    __block NSString *printedString;
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        printedString = stringToPrint;
    }];
    
    
    void *addr = dlsym(RTLD_DEFAULT, "kCGImagePropertyExifDateTimeOriginal");
    XCTAssert(addr == &kCGImagePropertyExifDateTimeOriginal);
    
    id foo = (__bridge id)(*(void**) addr);
    
    XCTAssert([foo isEqualToString:(id)kCGImagePropertyExifDateTimeOriginal]);
    
    [runtime evaluateScript:@"print(kCGImagePropertyExifDateTimeOriginal + '');"]; // DateTimeOriginal
    
    XCTAssert([printedString isEqualToString:(id)kCGImagePropertyExifDateTimeOriginal], @"Got: '%@'", printedString);
    
    [runtime evaluateScript:@"print(kCGImagePropertyExifDateTimeOriginal);"]; // DateTimeOriginal
    XCTAssert([printedString isEqualToString:(id)kCGImagePropertyExifDateTimeOriginal], @"Got: '%@'", printedString);
    
    
    [runtime shutdown];
    
}

- (void)testStringPassing { // Currently failing, look for 5C54337E-CBF3-4323-9EDB-268DF924CF15 for a fix.
    
    __block NSString *printedString;
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        printedString = stringToPrint;
    }];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        NSLog(@"exception: %@", exception);
        XCTAssert(NO);
    }];
    
    [runtime evaluateScript:@"var s = NSString.stringWithString('/foo/bar.png').lastPathComponent().stringByDeletingPathExtension(); print(s);"];
    
    XCTAssert([printedString isEqualToString:@"bar"]);
    
    [runtime evaluateScript:@"print('foo' + s); s = null;"];
    
    XCTAssert([printedString isEqualToString:@"foobar"], @"Got '%@'", printedString);
    
    
    [runtime shutdown];
    
}

- (void)testNSNullNull {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    XCTAssert([[runtime evaluateScript:@"NSNull.null() != null;"] toBOOL]); // This guy is still an object that can be passed around.
    [runtime shutdown];
    
}

- (void)testFalseIsFalseAndTrueIsTrue {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    XCTAssert(![[runtime evaluateScript:@"false;"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"true;"] toBOOL]);
    XCTAssert(![[runtime evaluateScript:@"var x = true; x = false; x;"] toBOOL]);
    [runtime shutdown];
    
}

- (void)testBoolFunctionReturnValue {
    
    FJSRuntime *runtime = [FJSRuntime new];
    [runtime evaluateScript:@"ft = function() { var f = false; return f }"];
    
    FJSValue *v = [runtime callFunctionNamed:@"ft" withArguments:@[]];
    
    XCTAssert(![v toBOOL]);
    
    [runtime shutdown];
    
}

- (void)testModuleFunctionExists {
    
    NSString *moduleScript = @"module.exports = { aFunc: function(a) { return a + 1; }, };";
    FJSRuntime *runtime = [FJSRuntime new];
    FJSValue *module = [runtime evaluateAsModule:moduleScript];
    
    XCTAssert(module);
    
    XCTAssert(module[@"aFunc"]);
    
    FJSValue *v = [module invokeMethodNamed:@"aFunc" withArguments:@[@"1"]];
    XCTAssert([v toInt] == 2);
    
    XCTAssert([module[@"aFuncNotThere"] isUndefined]);
    
    [runtime evaluateScript:@"d = {}"];
    XCTAssert([runtime[@"d"][@"foo"] isUndefined]);
    
    
    // What does JSC do? It should also return undefined.
    JSContext *ctx = [[JSContext alloc] init];
    [ctx evaluateScript:@"d = {}"];
    JSValue *jsv = ctx[@"d"];
    XCTAssert(jsv);
    XCTAssert([jsv[@"blah"] isUndefined]);
    
}

- (void)testDictionaryTying {
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime evaluateScript:@"FJSTestClass.checkDictionary({a:1, b:2, c:3})"];
    [runtime evaluateScript:@"FJSTestClass.checkDictionary({c:1, b:2, a:3})"];
    
    [runtime shutdown];
    
}

- (void)testStringThing {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *v = [runtime evaluateScript:@"NSString.stringWithString('abc')"];
    
    XCTAssert([[v toObject] hasPrefix:@"a"]);
    
    v = [runtime evaluateScript:@"NSString.stringWithString('abc').startsWith('a')"];
    
    
    XCTAssert([[v toObject] isKindOfClass:[NSNumber class]]);
    
    [runtime shutdown];
}

- (void)testArrayLength {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *v = [runtime evaluateScript:@"NSArray.arrayWithObject(1)"];
    
    XCTAssert([[v toObject] isKindOfClass:[NSArray class]]);
    
    v = [runtime evaluateScript:@"NSArray.arrayWithObject(1).length"];
    XCTAssert(v);
    XCTAssert([v toInt] == 1);
    
    runtime[@"someArray"] = @[@(1), @(2)];
    
    v = [runtime evaluateScript:@"someArray.length"];
    
    XCTAssert([v toInt] == 2);
    
    [runtime shutdown];
}


- (void)testArrayForEach {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block int blockCountCalled = 0;
    void (^blockA)(void) = ^void() { blockCountCalled += 1; };
    void (^blockB)(void) = ^void() { blockCountCalled += 2; };
    void (^blockC)(void) = ^void() { blockCountCalled += 3; };
    
    NSArray *a = @[blockA, blockB, blockC];
    
    runtime[@"testArray"] = a;
    
    [runtime evaluateScript:@"testArray.forEach(function(b) { b(); });"];
    
    XCTAssert(blockCountCalled == 6, @"blockCountCalled was wrong, got %d", blockCountCalled);
    
    [runtime shutdown];
}



- (void)testCommandSelector {
    
    FJSSimpleTestsMethodCalled = 0;
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *v = [runtime evaluateScript:@"var f = FJSTestClass.new(); f.randomSelector_withArgument(1, 2);"];
    
    XCTAssert([v toInt] == 2011);
    
    [runtime evaluateScript:@"f = null;"];
    
    [runtime shutdown];
    
    XCTAssert(FJSSimpleTestsMethodCalled == 1);
    
}

- (void)testCommandSelector2 {

    FJSSimpleTestsMethodCalled = 0;
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *v = [runtime evaluateScript:@"var f = FJSTestClass.new(); f.callFunction(function(foo) { if (foo == 3) { f.randomSelector_withArgument(1, 2); }; return 1978;});"];
    
    XCTAssert([v toInt] == 1978, @"Got: %d", [v toInt]);
    
    [runtime evaluateScript:@"f = null;"];
    
    [runtime shutdown];
    
    XCTAssert(FJSSimpleTestsMethodCalled == 1);

}

- (void)testDictionaryNumber {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime evaluateScript:@"function f (d) { return d['key'] }"];
    
    FJSValue *k = [runtime callFunctionNamed:@"f" withArguments:@[@{@"key": @(YES)}]];
    
    XCTAssert([k toObject]);
    XCTAssert([[k toObject] isKindOfClass:[NSNumber class]]);
    XCTAssert([[k toObject] boolValue]);
    
    [runtime shutdown];
    
    
    
}

- (void)testUndefinedVoidReturn {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *u = [runtime evaluateScript:@"var s = NSMutableSet.set(); s.removeAllObjects();"];
    
    XCTAssert([u isUndefined]);
    
    XCTAssert([[runtime evaluateScript:@"FJSReturnVoid()"] isUndefined]);
    
    [runtime evaluateScript:@"s=null"];
    
    [runtime shutdown];
    
}

- (void)testBlockPass {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    
    [runtime evaluateScript:@"function funk (d) { d() }"];
    
    __block BOOL blockCalled = NO;
    
    [runtime callFunctionNamed:@"funk" withArguments:@[^{
        blockCalled = YES;
    }]];
    
    XCTAssert(blockCalled);
    
    [runtime shutdown];
    
    
}

- (void)testQueueThing {
    
    
    __block BOOL blockCalled = NO;
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime dispatchOnQueue:^{
        
        [runtime dispatchOnQueue:^{
            
            [runtime dispatchOnQueue:^{
                
                blockCalled = YES;
                
            }];
            
            
        }];
        
    }];
    
    XCTAssert(blockCalled);
    
    [runtime shutdown];
}

- (void)testDefaultHTTPApp {
    
    [FJSRuntime loadFrameworkAtPath:@"/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework"];
    
    NSURL *u = CFBridgingRelease(LSCopyDefaultApplicationURLForURL((__bridge CFURLRef)[NSURL URLWithString:@"http://apple.com/"], kLSRolesViewer, nil));
    XCTAssert(u);
    
    // Note: this is currently failing, and I'm not sure it's something I want to support yet.
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *vu = [runtime evaluateScript:@"LSCopyDefaultApplicationURLForURL(NSURL.URLWithString('http://apple.com/'), kLSRolesViewer, null)"];
    
    XCTAssert([[vu toObject] isEqualTo:u]);
    
    [runtime shutdown];
    
    
}

- (void)testHandle {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *vu = [runtime evaluateScript:
                    @"var ptr = FJSPointer.valuePointer();\n"
                    @"FJSTestClass.getInt(ptr);\n"
                    @"ptr\n"];
    
    XCTAssert([vu toInt] == 74, @"Got %d", [vu toInt]);
    
    [runtime evaluateScript:@"FJSXAssert(ptr.toInt() == 74)"];
    
    [runtime evaluateScript:@"ptr=null;"];
    
    vu = nil;
    
    [runtime shutdown];
}

- (void)testHandle2 {
    
    NSScanner *s = [[NSScanner alloc] initWithString:@"123 3.14159"];
    int i;
    [s scanInt:&i];
    assert(i == 123);
    double d;
    [s scanDouble:&d];
    XCTAssert(FJSEqualFloats(d, 3.14159), @"Got %f", d);
    
    FJSRuntime *runtime = [FJSRuntime new];

    FJSValue *vu = [runtime evaluateScript:@"var scanner = NSScanner.alloc().initWithString_('123 3.14159');\n"
                                           @"var ptr = FJSPointer.valuePointer();\n"
                                           @"scanner.scanInteger(ptr);\n"
                    @"ptr;\n"];
    
    XCTAssert([vu toInt] == 123, @"Got %ld", [vu toLong]);
    [runtime evaluateScript:@"FJSXAssert(ptr.toInt() == 123)"];
    
    vu = [runtime evaluateScript:@"scanner.scanDouble(ptr); ptr;"];
    
    XCTAssert(FJSEqualFloats([vu toFloat], 3.14159), @"Got %f", [vu toFloat]);
    
    [runtime evaluateScript:@"FJSXAssert(ptr.toFloat() == 3.14159)"];
    
    [runtime evaluateScript:@"ptr=null; scanner=null;"];
    [runtime shutdown];
}

- (void)testErrHandle {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *vu = [runtime evaluateScript:
                    @"var ptr = FJSPointer.objectPointer();\n"
                    @"FJSTestClass.getError(ptr);\n"
                    @"ptr\n"];
    
    NSError *err = [vu toObject];
    
    debug(@"err: %p", err);
    debug(@"err address: %p", &err);
    
    XCTAssert(err);
    XCTAssert([[err domain] isEqualToString:@"Foo"]);
    XCTAssert([err code] == 78);
    
    [runtime evaluateScript:@"ptr=null;"];
    
    [runtime shutdown];
    
}


- (void)testRectHandle {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *vu = [runtime evaluateScript:
                    @"var r = NSMakeRect(1,2,3,4);"
                    @"FJSTestClass.doubleRect(FJSPointer.pointerWithValue(r));\n"
                    @"r;\n"];
    
    NSRect r = [vu toCGRect];
    
    XCTAssert(CGRectEqualToRect(r, NSMakeRect(2, 4, 6, 8)), @"Got %@", NSStringFromRect(r));
    
    [runtime evaluateScript:@"r=null;"];
    
    [runtime shutdown];
    
}

- (void)testStringEquality {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"string1"] = @"Foo";
    
    XCTAssert([[runtime evaluateScript:@"string1 == 'Foo'"] toBOOL]);
    // XCTAssert([[runtime evaluateScript:@"string1 === 'Foo'"] toBOOL]); // We can't do strict equality if string1 continues to be an NSString :(
    XCTAssert([[runtime evaluateScript:@"String(string1) === 'Foo'"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"string1.isEqualToString('Foo')"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testSelectorsAsKeys {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        XCTFail(@"%@", exception);
    }];
    
    [runtime evaluateScript:@"var c = FJSTestClass.new(); var m = FJSTestSelectorClass.new();"];
    
    NSDictionary *expected = @{
        @"c['joinString:withString:']('a', 'b')": @"a-b",
        @"c['joinString:withString']('a', 'b')": @"a-b",
        @"c['shadowJoin:with:']('a', 'b')": @"a~b",
        @"c['preferShadow:with:'](1, 2)": @"shadow",
        @"FJSTestClass['classJoinString:withString:']('a', 'b')": @"a+b",
        
        // There's an under:score: as well, which shouldn't be mixed up with under_score:
        @"m['under_score:']('a')": @"under_score a",
        @"m['under:score:']('a', 'b')": @"wrong method",
        @"m.under_score_('a', 'b')": @"wrong method",
        @"m['under_score:with_more:']('a', 'b')": @"under_score:a with_more:b",
        @"m['under_score:with_more']('a', 'b')": @"under_score:a with_more:b",
        @"FJSTestSelectorClass['class_under:']('a')": @"class_under:a",
        
        // A little of both.
        @"c['joinString:withString_']('a', 'b')": @"a-b",
        
        @"typeof m['not_there:']": @"undefined",
    };
    
    for (NSString *script in expected) {
        XCTAssertEqualObjects([[runtime evaluateScript:script] toObject], expected[script], @"%@", script);
    }
    
    [runtime evaluateScript:@"c = null; m = null;"];
    [runtime shutdown];
}

- (void)testLabeledArguments {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        XCTFail(@"%@", exception);
    }];
    
    [runtime evaluateScript:@"var c = FJSTestClass.new(); var m = FJSTestSelectorClass.new(); var d = NSMutableDictionary.new(); var a = NSMutableArray.new();"];
    
    NSDictionary *expected = @{
        // There isn't a setObject: or a joinString:, so these only work with the rest of the selector. Twice, for the cached symbols.
        @"d.setObject('v', {forKey: 'k'}); d.setObject('v2', {forKey: 'k2'}); d.objectForKey('k') + d.objectForKey('k2')": @"vv2",
        @"c.joinString('a', {withString: 'b'})": @"a-b",
        @"c.joinString(null, {withString: undefined})": @"(null)-(null)",
        @"c['joinString']('a', {'withString': 'b'})": @"a-b",
        @"var k = 'withString'; c.joinString('a', {[k]: 'b'})": @"a-b",
        @"typeof c.joinString": @"function",
        @"String('joinString' in c)": @"true",
        
        @"String(c.addDouble(120, {float: 4.5}))": @"124.5",
        @"String(c.float(10, {addDouble: 12}))": @"2", // d - f, and not the other way around.
        
        // Things on the prototype aren't part of the selector.
        @"Object.prototype.extra = 1; var s = c.joinString('a', {withString: 'b'}); delete Object.prototype.extra; s": @"a-b",
        
        // Class methods.
        @"FJSTestClass.classJoinString('a', {withString: 'b'})": @"a+b",
        @"String(NSColor.colorWithRed(1, {green: 0.5, blue: 0, alpha: 1}).greenComponent())": @"0.5",
        
        // More than one method starts with load, and one of them is load:
        @"m.load('a')": @"load:a",
        @"m.load('a', {from: 'b'})": @"load:a from:b",
        @"m.load('a', {from: 'b', into: 'c'})": @"load:a from:b into:c",
        @"m.load('a', {options: {from: 'z'}})": @"load:a options:z",
        
        // If the arguments work as they are, then that's what gets called.
        @"m.load_options('a', {from: 'z'})": @"load:a options:z",
        @"m.loadOptions('a', {from: 'z'})": @"load:a options:z",
        
        // title doesn't take any arguments, but title:style: does.
        @"m.title()": @"title",
        @"m.title('a', {style: 'b'})": @"title:a style:b",
        
        // Underscores, inFJSRuntime: shadows, and things which aren't objects.
        @"m.under('a', {score: 'b'})": @"wrong method",
        @"m.snake_case('a', {with_more: 'b'})": @"snake_case:a with_more:b",
        @"c.shadowJoin('a', {with: 'b'})": @"a~b",
        @"c.preferShadow(1, {with: 2})": @"shadow",
        @"m.numbers(3, {and: 4.5, range: NSMakeRange(1, 2)})": @"3 4.5 {1, 2}",
        @"m.call(1, {block: null})": @"no block",
        
        // Collections answer valueForKey: for just about anything, whether they're empty or not.
        @"a.insertObject('one', {atIndex: 0}); a.insertObject('zero', {atIndex: 0}); a.componentsJoinedByString(',')": @"zero,one",
        @"var a2 = NSMutableArray.new(); a2.addObject(NSDictionary.dictionary()); a2.insertObject('x', {atIndex: 0}); a2.objectAtIndex(0)": @"x",
        @"NSUserDefaults.new().setObject.toString()": @"setObject",
    };
    
    for (NSString *script in expected) {
        NSString *result = [[runtime evaluateScript:script] toObject];
        XCTAssertEqualObjects(result, expected[script], @"%@", script);
    }
    
    [runtime evaluateScript:@"c = null; m = null; d = null; a = null; a2 = null; s = null;"];
    [runtime shutdown];
}

// Things that aren't there still aren't there, and things which are don't get hidden.
- (void)testLabeledArgumentsDontHideValues {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        XCTFail(@"%@", exception);
    }];
    
    runtime[@"d"]      = @{@"setObject": @"stored", @"name": @"n"};
    runtime[@"people"] = @[@{@"insertObject": @"stored", @"name": @"n"}];
    
    [runtime evaluateScript:@"var c = FJSTestClass.new(); var m = FJSTestSelectorClass.new();"];
    
    for (NSString *script in @[
        @"d.setObject == 'stored'",
        @"d.missing === null",
        @"people.insertObject.objectAtIndex(0) == 'stored'",
        @"people.name.objectAtIndex(0) == 'n'",
        @"m.emptyIvar === null",
        @"typeof c.notAMethodAtAll === 'undefined'",
        @"typeof c.joinStrin === 'undefined'",
        @"typeof FJSTestClass.joinString === 'undefined'", // It's an instance method.
        @"typeof c.classJoinString === 'undefined'",       // And this one is a class method.
    ]) {
        XCTAssert([[runtime evaluateScript:script] toBOOL], @"%@", script);
    }
    
    [runtime evaluateScript:@"c = null; m = null; d = null; people = null;"];
    [runtime shutdown];
}

- (void)testLabeledArgumentExceptions {
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    
    __block NSString *reported = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        reported = [exception reason];
    }];
    
    [runtime evaluateScript:@"var c = FJSTestClass.new(); var m = FJSTestSelectorClass.new(); function caught(f) { try { f(); return 'nothing'; } catch (e) { return e.message; } }"];
    
    NSDictionary *expected = @{
        @"c.joinString('a', {withStrin: 'b'})": @"does not have a method named joinString:withStrin:",
        @"c.joinString('a', {withString: 'b', extra: 1})": @"does not have a method named joinString:withString:extra:",
        @"c.joinString('a', {})": @"could not find any selector parts",
        @"c.joinString('a', {'withString:': 'b'})": @"adds the colons",
        @"c.joinString()": @"The rest of the selector goes in an object",
        @"c.joinString('a')": @"The rest of the selector goes in an object",
        @"c.joinString('a', 'b')": @"The rest of the selector goes in an object",
        @"c.joinString('a', ['b'])": @"The rest of the selector goes in an object",
        @"c.joinString('a', null)": @"The rest of the selector goes in an object",
        @"c.joinString('a', NSDictionary.dictionary())": @"The rest of the selector goes in an object",
        @"c.joinString('a', new Proxy({}, {ownKeys() { throw new Error('keys boom'); }}))": @"keys boom",
        @"c.joinString('a', 'b', {withString: 'c'})": @"The rest of the selector goes in an object",
        @"c.joinString('a', {get withString() { throw new Error('boom'); }})": @"boom",
        @"var f = c.joinString; f('a', {withString: 'b'})": @"needs to be called on an Objective-C object",
    };
    
    for (NSString *script in expected) {
        NSString *message = [[runtime evaluateScript:[NSString stringWithFormat:@"caught(function() { %@ })", script]] toObject];
        XCTAssert([message containsString:expected[script]], @"%@ gave us '%@'", script, message);
        XCTAssertNil(reported, @"%@", script);
    }
    
    // There's a load:, so this is the same mistake it's always been.
    [runtime evaluateScript:@"m.load('a', {nope: 'b'})"];
    XCTAssert([reported containsString:@"load: requires 1 argument, but JavaScript passed 2 arguments"], @"%@", reported);
    
    [runtime evaluateScript:@"c = null; m = null;"];
    [runtime shutdown];
}

- (void)testLabeledArgumentsAreProtected {
    
    BOOL wasSynchronous = [FJSRuntime useSynchronousGarbageCollectForDebugging];
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
    
    FJSRuntime *runtime = [[FJSRuntime alloc] init];
    __weak FJSRuntime *weakRuntime = runtime;
    
    runtime[@"collectGarbage"] = ^{
        [weakRuntime garbageCollect];
    };
    
    // Nothing but the call is holding on to what these getters return.
    FJSValue *v = [runtime evaluateScript:
        @"function make(k) { return {key: k}; }\n"
        @"function junk() { var a = []; for (var i = 0; i < 20000; i++) { a.push({key: 'junk'}); } return a.length; }\n"
        @"var m = FJSTestSelectorClass.new();\n"
        @"m.joinA(make('a'), {get b() { return make('b'); }, get c() { return make('c'); }, get d() { return make('d'); }, get end() { collectGarbage(); junk(); return 1; }});"];
    
    XCTAssertEqualObjects([v toObject], @"a,b,c,d");
    
    [runtime evaluateScript:@"m = null;"];
    [runtime shutdown];
    
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:wasSynchronous];
}

- (void)testObjectForKeyedSubscriptStuff {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        XCTAssert(NO);
    }];
    
    FJSValue *vu = [runtime evaluateScript:
                    @"var r = FJSTestClass.new();"
                    @"r.randomString = 'hi!';\n"
                    @"r;"];
    
    debug(@"vu[@randomString]: '%@'", vu[@"randomString"]);
    
    XCTAssert([[vu[@"randomString"] toObject] isEqualToString:@"hi!"]);
    
    [runtime evaluateScript:@"r = null;"];
    
    [runtime shutdown];
}

- (void)testJSObjectForKeyedSubscriptStuff {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        XCTAssert(condition);
        passedAssertion = condition;
    };
    
    FJSValue *f = [FJSValue valueWithNewObjectInRuntime:runtime];
    runtime[@"f"] = f;
    
    f[@"foo"] = @(123);
    
    [runtime evaluateScript:@"XCTAssert(f.foo == 123);"];
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}


- (void)testLoadingSystemFramework {
    
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        XCTAssert(condition);
        passedAssertion = condition;
    };
    
    [runtime evaluateScript:@"fjsimport('UniformTypeIdentifiers');"];
    [runtime evaluateScript:@"XCTAssert(UTTypeFolder == 'public.folder');"];
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}

- (void)testJSFunctionOnMainThreadSync {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL waiting = YES;
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        passedAssertion = condition;
        waiting = NO;
    };
    
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [runtime evaluateScript:@"DispatchQueue.syncOnMain(function () { XCTAssert(NSThread.isMainThread()); });"];
    });
    
    while (waiting) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        [NSThread sleepForTimeInterval:.01];
    }
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}

- (void)testJSFunctionOnMainThreadAsync {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL waiting = YES;
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        passedAssertion = condition;
        waiting = NO;
    };
    
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [runtime evaluateScript:@"DispatchQueue.asyncOnMain(function () { XCTAssert(NSThread.isMainThread()); });"];
    });
    
    while (waiting) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        [NSThread sleepForTimeInterval:.01];
    }
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}

- (void)testJSFunctionOnBackgroundThreadAsync {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL waiting = YES;
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        passedAssertion = condition;
        waiting = NO;
    };
    
    [runtime evaluateScript:@"DispatchQueue.asyncOnBackground(function () { XCTAssert(!NSThread.isMainThread()); });"];
    
    
    while (waiting) {
        [NSThread sleepForTimeInterval:.01];
    }
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}

- (void)testJSFunctionOnBackgroundThreadSync {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL waiting = YES;
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        passedAssertion = condition;
        waiting = NO;
    };
    
    [runtime evaluateScript:@"DispatchQueue.syncOnBackground(function () { XCTAssert(!NSThread.isMainThread()); });"];
    
    while (waiting) {
        [NSThread sleepForTimeInterval:.01];
    }
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}

- (void)testJSONSerialization {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    [runtime setPrintHandler:^(FJSRuntime * _Nonnull rt, NSString * _Nonnull stringToPrint) {
        debug(@"stringToPrint: '%@'", stringToPrint);
    }];
    
    FJSValue *v = [runtime evaluateScript:@"JSON.stringify(FJSReturnArrayOfDictionaries());"];
    
    NSString *s = [v toObject];
    
    XCTAssert([s isKindOfClass:[NSString class]]);
    
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    
    NSError *outErr;
    NSArray *ar = [NSJSONSerialization JSONObjectWithData:d options:0 error:&outErr];
    
    XCTAssert([ar isKindOfClass:[NSArray class]]);
    
    XCTAssert([ar isEqualToArray:FJSReturnArrayOfDictionaries()]);
    
    v = [runtime evaluateScript:@"JSON.stringify({x: NSString.stringWithString('Hello, World')});"];
    s = [v toObject];
    XCTAssert([s isKindOfClass:[NSString class]]);
    XCTAssert([s isEqualToString:@"{\"x\":\"Hello, World\"}"]);
    
    v = [runtime evaluateScript:@"JSON.stringify(NSNumber.numberWithInt(4));"];
    s = [v toObject];
    XCTAssert([s isKindOfClass:[NSString class]]);
    XCTAssert([s isEqualToString:@"4"]);
    
    v = [runtime evaluateScript:@"JSON.stringify(NSNull.null());"];
    s = [v toObject];
    
    XCTAssert([s isKindOfClass:[NSString class]]);
    XCTAssert([s isEqualToString:@"null"]);
    
    
    v = [runtime evaluateScript:@"JSON.stringify(NSNumber.numberWithBool(false));"];
    s = [v toObject];
    XCTAssert([s isKindOfClass:[NSString class]]);
    XCTAssert([s isEqualToString:@"false"], @"Got %@", s);
    
    [runtime shutdown];
    
}

//#define FJS_Text_Instance_Equality 1
#ifdef FJS_Text_Instance_Equality
// I can get a similar test to fail in Acorn, but I can't here. It's a little nutty whyyy.
- (void)testSharedInstanceEquality {
    
    //[FJSValue setCaptureJSValueInstancesForDebugging:YES];
    
    FJSRuntime *runtime = [FJSRuntime new];
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        debug(@"passedAssertion: %d", passedAssertion);
        passedAssertion = condition;
    };
    
    [runtime evaluateScript:@"var a = FJSTestClass.sharedInstance(); var b = FJSTestClass.sharedInstance(); XCTAssert(a == b);"];
    
    // For this to pass, FJSAssociateValuesForEquality needs to be defined in FJSValue
    XCTAssert(passedAssertion);
    
    [runtime garbageCollect];
    
    // Do it again because singletons are a bit odd.
    
    [runtime evaluateScript:@"var a = FJSTestClass.sharedInstance(); var b = FJSTestClass.sharedInstance(); XCTAssert(a == b);"];
    
    XCTAssert(passedAssertion);
    
    [runtime evaluateScript:@"a = null;"];
    
    [runtime garbageCollect];
    
    [runtime evaluateScript:@"XCTAssert(b != null);"];
    
    
    [runtime evaluateScript:@"b = null;"];
    
    [runtime shutdown];
    
}
#endif


- (void)testCrasherWithReplace {
    
    // This test currently crashes.
    
    FJSRuntime *runtime = [FJSRuntime new];
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        debug(@"exception: '%@'", exception);
        XCTAssert(NO);
    }];
    
    __block BOOL passedAssertion = NO;
    runtime[@"XCTAssert"] = ^(BOOL condition) {
        passedAssertion = condition;
    };
    
    
    [runtime evaluateScript:@"var page = '$title$';\n"
                             "var filePath = NSString.stringWithString('/foo/bar/blah.png');\n"
                             "var fileBaseName = filePath.lastPathComponent().stringByDeletingPathExtension();\n"
                             "page = page.replace('$title$', fileBaseName);\n"
                             "XCTAssert(page === 'blah'); filePath = null; fileBaseName = null;"];
    
    XCTAssert(passedAssertion);
    
    [runtime shutdown];
}

- (FJSRuntime*)runtimeFailingOnExceptions {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        XCTFail(@"Unexpected exception: %@", exception);
    }];
    
    return runtime;
}

- (NSString*)writeModules:(NSDictionary<NSString*, NSString*>*)files {
    
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    
    for (NSString *name in files) {
        NSString *path = [dir stringByAppendingPathComponent:name];
        [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        XCTAssert([files[name] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    }
    
    [self addTeardownBlock:^{
        [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
    }];
    
    return dir;
}

#pragma mark -
#pragma mark Things which used to crash

- (FJSRuntime*)runtimeCollectingExceptionsIn:(NSMutableArray<NSString*>*)exceptions {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        [exceptions addObject:[exception reason]];
    }];
    
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    return runtime;
}

// Fill up the JS heap and the malloc heap so that anything which was wrongly collected gets written over.
- (void)churnGarbageInRuntime:(FJSRuntime*)runtime {
    
    for (int i = 0; i < 3; i++) {
        @autoreleasepool {
            [runtime evaluateScript:@"(function() { var a = []; for (var i = 0; i < 50000; i++) { a.push({ i : i, f : function() { return i; } }); } })(); null;"];
            [runtime garbageCollect];
        }
    }
}

- (void)testBadCallsAreExceptions {
    
    NSArray<NSString*> *scripts = @[
        @"var f = NSString.string; f();",                                // A method without an object.
        @"new NSString();",
        @"NSString();",
        @"CGRectMake(1, 2, 3, 4)();",
        @"FJSReturnVoid(1);",                                            // Arguments to things that don't take any.
        @"noArgumentsBlock(1);",
        @"throwingBlock();",
        @"var it = NSArray.arrayWithObject('a')[Symbol.iterator](); it.next.call({});",
        @"FJSPointer.pointerWithValue(5);",
        @"edge.intPlusOne_(NSDate.date());",                             // Objects where they can't be.
        @"edge.rectIsZero_(NSString.stringWithString('x'));",
        @"edge.rectIsZero_({ x : 1 });",
        @"FJSTestCGRect({ x : 1 });",
    ];
    
    for (NSString *script in scripts) {
        
        NSMutableArray *exceptions = [NSMutableArray array];
        FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
        runtime[@"noArgumentsBlock"] = ^{ };
        runtime[@"throwingBlock"]    = ^id(void) { [NSException raise:NSGenericException format:@"block exception"]; return nil; };
        
        [runtime evaluateScript:script];
        XCTAssertEqual([exceptions count], 1, @"%@ %@", script, exceptions);
        
        // And we should still be in working order.
        XCTAssertEqual([[runtime evaluateScript:@"1 + 1"] toInt], 2);
        
        [runtime shutdown];
    }
}

- (void)testExceptionInDoFJSFunction {
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    
    FJSTestCallTaker *taker = [FJSTestCallTaker new];
    runtime[@"taker"] = taker;
    
    // These aren't rects, but it's up to doFJSFunction: to decide what to do about that.
    [runtime evaluateScript:@"taker.takeRect_({ x : 1 }); taker.takeRect_(NSString.stringWithString('x'));"];
    XCTAssertEqual([taker callCount], 2);
    XCTAssertEqual([exceptions count], 0);
    
    [taker setThrowException:YES];
    [runtime evaluateScript:@"taker.takeRect_(null);"];
    XCTAssertEqualObjects(exceptions, @[@"doFJSFunction exception"]);
    
    [runtime shutdown];
}

- (void)testExceptionInIndexedSubscript {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssert([[runtime evaluateScript:@"edge[0] == 'zero'"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"edge[1] === undefined"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testConvertingObjectsWithCycles {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    NSDictionary *d = [[runtime evaluateScript:@"var a = { x : 1 }; a.b = { c : a, y : 2 }; a;"] toObject];
    XCTAssertEqualObjects(d, (@{@"x": @(1), @"b": @{@"y": @(2)}}));
    
    NSArray *ar = [[runtime evaluateScript:@"var ar = [1]; ar.push([ar]); ar;"] toObject];
    XCTAssertEqualObjects(ar, (@[@(1), @[[NSNull null]]]));
    
    // The same thing twice isn't a cycle.
    d = [[runtime evaluateScript:@"var shared = { z : 3 }; ({ one : shared, two : shared });"] toObject];
    XCTAssertEqualObjects(d, (@{@"one": @{@"z": @(3)}, @"two": @{@"z": @(3)}}));
    
    [runtime shutdown];
}

- (void)testWrappedStringsAsCArguments {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"edge.selectorName_(NSString.stringWithString('foo:'))"] toObject], @"foo:");
    XCTAssertEqualObjects([[runtime evaluateScript:@"edge.cString_(NSString.stringWithString('foo'))"] toObject], @"foo");
    XCTAssertEqual([[runtime evaluateScript:@"edge.intPlusOne_(NSString.stringWithString('41'))"] toInt], 42);
    XCTAssert([[runtime evaluateScript:@"edge.returnBool_(NSDate.date()) === true"] toBOOL]);
    
    // Half of a surrogate pair isn't valid UTF-8, and symbols can't be turned into strings.
    XCTAssertNotNil([[runtime evaluateScript:@"edge.cString_('\\uD800')"] toObject]);
    XCTAssertEqualObjects([[runtime evaluateScript:@"edge.cString_(Symbol('x'))"] toObject], @"null");
    
    [runtime shutdown];
}

- (void)testMinusOneAsUnsigned {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssert([[runtime evaluateScript:@"edge.isUnsignedMax_(-1)"] toBOOL]);
    XCTAssertFalse([[runtime evaluateScript:@"edge.isUnsignedMax_(NaN)"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testNullStructArgument {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssert([[runtime evaluateScript:@"edge.rectIsZero_(null)"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"edge.rectIsZero_(undefined)"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testNullPointerToString {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssertNotNil([[runtime evaluateScript:@"'' + edge.nullPointer()"] toObject]);
    XCTAssertNotNil([[runtime evaluateScript:@"'' + NSData.data().bytes()"] toObject]);
    
    [runtime shutdown];
}

- (void)testBigIntsAndSymbols {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"10n"] toObject], @(10));
    XCTAssertNil([[runtime evaluateScript:@"Symbol('x')"] toObject]);
    
    [runtime shutdown];
}

- (void)testPassingABlockAfterCallingIt {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"b"] = ^{ };
    
    XCTAssertEqual([[runtime evaluateScript:@"b(); NSArray.arrayWithObject(b).count()"] toInt], 1);
    
    [runtime shutdown];
}

- (void)testBlockWithStructArgument {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    __block NSRange range = NSMakeRange(0, 0);
    runtime[@"takeRange"] = ^(NSRange r) { range = r; };
    
    [runtime evaluateScript:@"takeRange(NSMakeRange(3, 4));"];
    XCTAssert(NSEqualRanges(range, NSMakeRange(3, 4)));
    
    [runtime shutdown];
}

- (void)testArrayBufferFromData {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"data"] = [@"abc" dataUsingEncoding:NSUTF8StringEncoding];
    
    XCTAssertEqual([[runtime evaluateScript:@"new Uint8Array(data.toTypedArrayOfType(ArrayBuffer))[1]"] toInt], 'b');
    XCTAssertEqual([[runtime evaluateScript:@"new Uint8Array(data.toTypedArrayNoCopyOfType(ArrayBuffer))[2]"] toInt], 'c');
    
    [runtime shutdown];
}

- (void)testWrapperCollectedWhileValueIsHeld {
    
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    FJSValue *held = nil;
    
    @autoreleasepool {
        runtime[@"a"] = [[FJSTestClass alloc] initWithPassedInt:42];
        held = runtime[@"a"];
        runtime[@"a"] = nil;
    }
    
    [self churnGarbageInRuntime:runtime];
    
    runtime[@"b"] = held;
    XCTAssertEqual([[runtime evaluateScript:@"b.passedInt()"] toInt], 42);
    
    held = nil;
    [runtime shutdown];
}

- (void)testAsyncFunctionSurvivesGarbageCollection {
    
    [FJSRuntime setUseSynchronousGarbageCollectForDebugging:YES];
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    [runtime evaluateScript:@"var n = 0; (function() { for (var i = 0; i < 100; i++) { DispatchQueue.asyncOnMain(function() { n++; }); } })(); null;"];
    
    [self churnGarbageInRuntime:runtime];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"main queue"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [expectation fulfill];
    });
    [self waitForExpectations:@[expectation] timeout:10];
    
    XCTAssertEqual([[runtime evaluateScript:@"n"] toInt], 100);
    
    [runtime shutdown];
}

- (void)testAsyncFunctionAfterShutdown {
    
    @autoreleasepool {
        FJSRuntime *runtime = [self runtimeFailingOnExceptions];
        [runtime evaluateScript:@"DispatchQueue.asyncOnMain(function() { FJSAssert(false); }); null;"];
        [runtime shutdown];
    }
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"main queue"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [expectation fulfill];
    });
    [self waitForExpectations:@[expectation] timeout:10];
}

- (void)testCallingFunctionWithLotsOfArguments {
    
    // Making the wrappers for these is enough to get the garbage collector going.
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    [runtime evaluateScript:@"function countThem() { var n = 0; for (var i = 0; i < arguments.length; i++) { n += arguments[i].passedInt(); } return n; }"];
    
    for (int pass = 0; pass < 3; pass++) {
        @autoreleasepool {
            NSMutableArray *args = [NSMutableArray array];
            for (int i = 0; i < 30000; i++) {
                [args addObject:[[FJSTestClass alloc] initWithPassedInt:1]];
            }
            
            XCTAssertEqual([[runtime callFunctionNamed:@"countThem" withArguments:args] toInt], 30000);
        }
    }
    
    [runtime shutdown];
}

- (void)testCallFunctionNamedWithFJSValue {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    [runtime evaluateScript:@"function getX(o) { return o.x; }"];
    FJSValue *o = [[runtime evaluateScript:@"({ x : 5 })"] protect];
    
    XCTAssertEqual([[runtime callFunctionNamed:@"getX" withArguments:@[o]] toInt], 5);
    
    [o unprotect];
    [runtime shutdown];
}

- (void)testErrorPointerOutlivesAutoreleasePool {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    @autoreleasepool {
        [runtime evaluateScript:@"var err = FJSPointer.objectPointer(); edge.makeError_(err); null;"];
    }
    
    @autoreleasepool {
        XCTAssertEqual([[runtime[@"err"] toObject] code], 78);
        [runtime evaluateScript:@"err = null;"]; // Globals can stick around for a bit after shutdown, and then checkForValueLeaks complains.
    }
    
    [runtime shutdown];
}

- (void)testRuntimesOnMultipleThreads {
    
    // All of the runtimes share the symbol tables.
    dispatch_apply(8, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t thread) {
        @autoreleasepool {
            FJSRuntime *runtime = [FJSRuntime new];
            for (int i = 0; i < 20; i++) {
                FJSValue *v = [runtime evaluateScript:@"NSUUID.UUID().UUIDString(); NSCountedSet.set().count(); NSURLComponents.new().host(); NSDateComponents.new().year(); NSIndexPath.indexPathWithIndex(3).length() + CGRectMake(1, 2, 3, 4).size.width;"];
                XCTAssertEqual([v toInt], 4);
            }
            [runtime shutdown];
        }
    });
}

- (void)testDeeplyNestedObjects {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    id o = [[runtime evaluateScript:@"var a = {}; for (var i = 0; i < 200000; i++) { a = { a : a }; } a;"] toObject];
    XCTAssert([o isKindOfClass:[NSDictionary class]]);
    
    o = [[runtime evaluateScript:@"var a = [5]; for (var i = 0; i < 500; i++) { a = [a]; } a;"] toObject];
    for (int i = 0; i < 500; i++) {
        o = [o firstObject];
    }
    XCTAssertEqualObjects(o, @[@5]);
    
    [runtime evaluateScript:@"a = null;"];
    [runtime shutdown];
}

- (void)testCallsWhichCantBeMade {
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    
    NSUInteger count = 0;
    for (NSString *script in @[@"NSDecimalNumber.one().decimalValue()",
                               @"NSDecimalNumber.decimalNumberWithDecimal(null)",
                               @"NSArray.arrayWithObjects('a')",
                               @"NSSet.setWithObjects('a')",
                               @"NSDictionary.dictionaryWithObjectsAndKeys('a')",
                               @"NSArray.arrayWithObject(1).enumerateObjectsUsingBlock(5)",
                               @"NSArray.arrayWithObject(1).enumerateObjectsUsingBlock('abc')",
                               @"NSArray.arrayWithObject(1).enumerateObjectsUsingBlock(NSDate.date())",
                               @"NSFileManager.defaultManager().contentsOfDirectoryAtPath_error('/nope', NSDate.date())",
                               @"FJSPointer.pointerWithValue(NSLog)"]) {
        [runtime evaluateScript:script];
        count++;
        XCTAssertEqual([exceptions count], count, @"%@", script);
    }
    
    // It's fine to not care about the error.
    [runtime evaluateScript:@"NSFileManager.defaultManager().contentsOfDirectoryAtPath_error('/nope', null)"];
    XCTAssertEqual([exceptions count], count);
    
    [runtime shutdown];
}

- (void)testFormatStrings {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    // There's no way to pass anything along for the %@ to use.
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSString.stringWithFormat('%@ 50% %d 100%%')"] toObject], @"%@ 50% %d 100%");
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSString.stringWithFormat(NSString.stringWithString('%s'))"] toObject], @"%s");
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSString.alloc().initWithFormat('%@')"] toObject], @"%@");
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSString.stringWithString('%@')"] toObject], @"%@");
    
    [runtime shutdown];
}

- (void)testStructsWithPointersInThem {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    // NSHashTableCallBacks is a bunch of function pointers.
    XCTAssertEqual([[runtime evaluateScript:@"NSCountHashTable(NSCreateHashTable(NSObjectHashCallBacks, 0));"] toInt], 0);
    XCTAssertEqual([[runtime evaluateScript:@"NSCountMapTable(NSCreateMapTable(NSObjectMapKeyCallBacks, NSObjectMapValueCallBacks, 0));"] toInt], 0);
    
    [runtime shutdown];
}

- (void)testValuesOfTheWrongType {
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    
    @autoreleasepool {
        XCTAssert(CGRectEqualToRect([[runtime evaluateScript:@"5"] toCGRect], CGRectZero));
        XCTAssert(CGPointEqualToPoint([[runtime evaluateScript:@"undefined"] toCGPoint], CGPointZero));
        XCTAssert(CGRectEqualToRect([[runtime evaluateScript:@"CGSizeMake(1, 2)"] toCGRect], CGRectZero)); // Too small.
        XCTAssert(CGRectEqualToRect([[runtime evaluateScript:@"CGRectMake(1, 2, 3, 4)"] toCGRect], CGRectMake(1, 2, 3, 4)));
        
        XCTAssert([[runtime evaluateScript:@"NSDate"][@"nope"] isUndefined]);
        XCTAssert([[runtime evaluateScript:@"NSDate.date()"][@"nope"] isUndefined]);
        XCTAssertEqual([[runtime evaluateScript:@"CGSizeMake(1, 2)"][@"height"] toInt], 2);
        
        XCTAssertEqualObjects([[runtime evaluateScript:@"var r = CGRectMake(1, 2, 3, 4); r.size.width = NSDate.date(); isNaN(r.size.width)"] toObject], @YES);
        XCTAssertEqual([exceptions count], 0);
        
        [runtime evaluateScript:@"r = null; NSArray.array().toJSON.call({}, 1);"];
        XCTAssertEqual([exceptions count], 1);
    }
    
    [runtime shutdown];
}

- (void)testStrangeNames {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    unichar half = 0xD83D; // UTF8String is NULL for this.
    NSString *name = [NSString stringWithCharacters:&half length:1];
    
    runtime[name] = @5;
    XCTAssertEqual([runtime[name] toInt], 5);
    runtime[name] = nil;
    
    NSString *nilName = nil;
    XCTAssertFalse([runtime hasFunctionNamed:name]);
    XCTAssertFalse([runtime hasFunctionNamed:nilName]);
    
    [runtime shutdown];
    
    runtime[@"tooLate"] = @5; // This just needs to not crash.
}

- (void)testValueFromAnotherRuntime {
    
    FJSRuntime *one = [self runtimeFailingOnExceptions];
    FJSRuntime *two = [self runtimeFailingOnExceptions];
    
    two[@"o"] = [one evaluateScript:@"({ x : 5 })"];
    [one shutdown];
    
    XCTAssertEqual([[two evaluateScript:@"o.x"] toInt], 5);
    
    two[@"o"] = nil;
    [two shutdown];
}

- (void)testSettingValuesFromMultipleThreads {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    dispatch_apply(8, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t thread) {
        @autoreleasepool {
            for (int i = 0; i < 200; i++) {
                NSString *name = [NSString stringWithFormat:@"v%zu_%d", thread, i % 10];
                runtime[name] = @(i);
                runtime[name] = nil;
            }
        }
    });
    
    [runtime shutdown];
}

- (void)testMorePackageMains {
    
    NSString *dir = [self writeModules:@{
        @"a/package.json":       @"{\"main\": \"../b\"}",
        @"b/package.json":       @"{\"main\": \"../a\"}",
        @"noext/package.json":   @"{\"main\": \"lib/main\"}",
        @"noext/lib/main.js":    @"module.exports = 'noext';",
        @"folder/package.json":  @"{\"main\": \"lib\"}",
        @"folder/lib/index.js":  @"module.exports = 'folder';",
        @"start.js":             @"module.exports = require('./100% #1?.js');",
        @"100% #1?.js":          @"module.exports = 'odd';",
    }];
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    runtime[@"dir"] = dir;
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/noext')"] toObject], @"noext");
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/folder')"] toObject], @"folder");
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/start')"] toObject], @"odd");
    XCTAssertEqual([exceptions count], 0);
    
    [runtime evaluateScript:@"require(dir + '/a'); null;"]; // These point at each other. It just needs to give up.
    
    [runtime shutdown];
}

- (void)testDataFromArrayBuffer {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    @autoreleasepool {
        const char bytes[] = {1, 2, 3};
        XCTAssertEqualObjects([[runtime evaluateScript:@"NSData.dataFromTypedArray(new Uint8Array([1, 2, 3]).buffer)"] toObject], [NSData dataWithBytes:bytes length:3]);
        XCTAssertEqual([[runtime evaluateScript:@"NSData.data().toTypedArrayNoCopyOfType(Uint8Array).length"] toInt], 0);
    }
    
    [runtime shutdown];
}

- (void)testPointersOfTheWrongKind {
    
    // All of these used to write over memory they didn't own, or treat whatever was in there as an object.
    NSArray *scripts = @[
        @"NSAttributedString.alloc().initWithString('abc').attributesAtIndex_effectiveRange(0, FJSPointer.valuePointer());",
        @"NSAttributedString.alloc().initWithString('abc').attributesAtIndex_effectiveRange(0, NSDate.date());",
        @"NSDivideRect(CGRectMake(0, 0, 10, 10), FJSPointer.valuePointer(), FJSPointer.valuePointer(), 2, 0);",
        @"NSDivideRect(CGRectMake(0, 0, 10, 10), FJSPointer.pointerWithValue(CGSizeMake(1, 1)), FJSPointer.pointerWithValue(CGSizeMake(1, 1)), 2, 0);",
        @"NSScanner.scannerWithString('4.5').scanDecimal(FJSPointer.valuePointer());",
        @"NSScanner.scannerWithString('42').scanInt(FJSPointer.objectPointer());",
        @"NSFileManager.defaultManager().fileExistsAtPath_isDirectory('/tmp', FJSPointer.objectPointer());",
        @"CGPathCreateWithRect(CGRectMake(0, 0, 1, 1), NSDate.date());",
        @"CGColorCreate(CGColorSpaceCreateDeviceRGB(), [1, 0, 0, 1]);",
        @"CGPathIsEmpty(NSDate.date());",
        @"NSScanner.scannerWithString('42').scanDecimal(NSArray.arrayWithObject('q'));",
        @"NSUUID.UUID().getUUIDBytes(FJSPointer.valuePointer());",
        @"NSUUID.UUID().getUUIDBytes(NSMutableData.dataWithLength(16));",
        @"NSUUID.UUID().getUUIDBytes('abc');",
        @"CGColorSpaceGetName(NSDate.date());",
    ];
    
    for (NSString *script in scripts) {
        
        NSMutableArray *exceptions = [NSMutableArray array];
        FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
        
        [runtime evaluateScript:script];
        XCTAssertEqual([exceptions count], 1, @"%@ %@", script, exceptions);
        XCTAssertTrue([[exceptions firstObject] containsString:@"wrong type"], @"%@ %@", script, exceptions);
        
        [runtime shutdown];
    }
}

- (void)testPointersOfTheRightKind {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    XCTAssertEqual([[runtime evaluateScript:@"var p = FJSPointer.valuePointer(); NSScanner.scannerWithString('-42').scanInt(p); p.toInt()"] toInt], -42);
    XCTAssertEqual([[runtime evaluateScript:@"p = FJSPointer.valuePointer(); NSScanner.scannerWithString('-42').scanInteger(p); p.toDouble()"] toDouble], -42);
    XCTAssertEqual([[runtime evaluateScript:@"p = FJSPointer.valuePointer(); NSScanner.scannerWithString('4.5').scanFloat(p); p.toFloat()"] toDouble], 4.5);
    XCTAssertEqual([[runtime evaluateScript:@"p = FJSPointer.valuePointer(); NSScanner.scannerWithString('4.5').scanDouble(p); p.toDouble()"] toDouble], 4.5);
    
    // The same pointer can be used for different things.
    XCTAssertEqual([[runtime evaluateScript:@"NSScanner.scannerWithString('7').scanInt(p); p.toInt()"] toInt], 7);
    
    // uuid_t is an array. This used to write to a copy of the buffer, which was way too small.
    XCTAssertTrue([[runtime evaluateScript:@"var u = NSUUID.UUID(); p = FJSPointer.pointerWithValue(CGSizeMake(0, 0)); u.getUUIDBytes(p); NSUUID.alloc().initWithUUIDBytes(p).isEqual(u)"] toBOOL]);
    [runtime evaluateScript:@"u = null;"];
    
    XCTAssertTrue([[runtime evaluateScript:@"CGPathIsEmpty(CGPathCreateMutable())"] toBOOL]);
    XCTAssertEqual([[runtime evaluateScript:@"CGColorGetAlpha(CGColorCreateGenericRGB(1, 0, 0, .5))"] toDouble], .5);
    
    [runtime evaluateScript:@"p = null;"];
    [runtime shutdown];
}

- (void)testArrayAsString {
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    
    [runtime evaluateScript:@"NSClassFromString([1, 2]);"]; // This used to assert.
    [runtime evaluateScript:@"NSString.stringWithString('abc').hasPrefix([1, 2]);"];
    XCTAssertEqual([exceptions count], 2, @"%@", exceptions);
    
    [runtime shutdown];
}

- (void)testMutableArrayLength {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"var a = NSMutableArray.array(); a.push('a'); a.push('b'); a.push('c'); a.push('d'); a.componentsJoinedByString('')"] toObject], @"abcd");
    XCTAssertEqualObjects([[runtime evaluateScript:@"a.pop(); a.componentsJoinedByString('')"] toObject], @"abc");
    XCTAssertEqualObjects([[runtime evaluateScript:@"a.splice(0, 1); a.componentsJoinedByString('')"] toObject], @"bc");
    XCTAssertEqual([[runtime evaluateScript:@"a.length = 0; a.count()"] toInt], 0);
    [runtime evaluateScript:@"a = null;"];
    [runtime shutdown];
    
    NSMutableArray *exceptions = [NSMutableArray array];
    runtime = [self runtimeCollectingExceptionsIn:exceptions];
    [runtime evaluateScript:@"NSArray.arrayWithObject('a').push('b');"];
    [runtime evaluateScript:@"NSMutableArray.array().length = 5;"];
    XCTAssertEqual([exceptions count], 2, @"%@", exceptions);
    [runtime shutdown];
}

- (void)testDeleteFromDictionary {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:@{@"a": @1, @"b": @2}];
    
    runtime[@"d"] = d;
    [runtime evaluateScript:@"delete d.a; delete d['nope'];"];
    XCTAssertEqualObjects(d, @{@"b": @2});
    
    runtime[@"d"] = nil;
    [runtime shutdown];
}

- (void)testCreateMethodsAreNotRetained {
    
    __weak id weakThing = nil;
    id thing = nil;
    
    @autoreleasepool {
        FJSRuntime *runtime = [self runtimeFailingOnExceptions];
        runtime[@"edge"] = [FJSBridgeEdgeCases new];
        
        thing = [[runtime evaluateScript:@"edge.createThing()"] toObject];
        weakThing = thing;
        
        for (NSInteger i = 0; i < 50; i++) {
            [runtime evaluateScript:@"'' + edge.createThing(); null;"];
        }
        
        runtime[@"edge"] = nil;
        [runtime shutdown];
    }
    
    XCTAssertNotNil(weakThing); // We're still holding on to it, so it had better be there.
    XCTAssertEqualObjects(thing, @[]);
}

- (void)testDescriptionThatIsNotAString {
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"'' + NSException.exceptionWithName_reason_userInfo('a', NSNumber.numberWithInt(3), null)"] toObject], @"3");
    XCTAssertEqual([exceptions count], 0);
    
    [runtime evaluateScript:@"throw NSException.exceptionWithName_reason_userInfo('a', NSNumber.numberWithInt(3), null);"];
    XCTAssertEqualObjects(exceptions, @[@"3"]);
    
    [runtime shutdown];
}

- (void)testDatabaseQueriesWithoutArguments {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    @autoreleasepool {
        [runtime evaluateScript:@"var db = FJSDatabase.databaseWithPath(null); db.open(); db.executeUpdate('create table t (a integer, b text)');"];
        XCTAssertTrue([[runtime evaluateScript:@"db.executeUpdate(\"insert into t values (5, 'five')\")"] toBOOL]);
        XCTAssertEqual([[runtime evaluateScript:@"db.intForQuery('select a from t')"] toInt], 5);
        XCTAssertEqualObjects([[runtime evaluateScript:@"db.stringForQuery('select b from t')"] toObject], @"five");
        XCTAssertEqual([[runtime evaluateScript:@"db.intForQuery('select a from t where a = 99')"] toInt], 0);
        
        // These have something to bind, and nothing to bind to it. They'd read off the end of the arguments.
        XCTAssertNil([[runtime evaluateScript:@"db.executeQuery('select ?')"] toObject]);
        XCTAssertFalse([[runtime evaluateScript:@"db.executeUpdate('insert into t values (?, ?)')"] toBOOL]);
        XCTAssertEqual([[runtime evaluateScript:@"db.intForQuery('select ?')"] toInt], 0);
        
        XCTAssertTrue([[runtime evaluateScript:@"db.executeUpdate_withArgumentsInArray('insert into t values (?, ?)', [6, 'six'])"] toBOOL]);
        XCTAssertEqual([[runtime evaluateScript:@"db.intForQuery('select count(*) from t')"] toInt], 2);
        
        [runtime evaluateScript:@"db.close(); db = null;"];
    }
    
    [runtime shutdown];
}

- (void)testFunctionsWithCallbacks {
    
    // The arguments of a block or function pointer used to be counted as arguments of the function it's being passed to.
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    __block NSInteger elementCount = 0;
    runtime[@"countElement"] = ^(const CGPathElement *element) { elementCount++; };
    [runtime evaluateScript:@"CGPathApplyWithBlock(CGPathCreateWithRect(CGRectMake(0, 0, 5, 5), null), countElement);"];
    XCTAssertEqual(elementCount, 5);
    
    [runtime evaluateScript:@"CFArrayApplyFunction(NSArray.array(), CFRangeMake(0, 0), null, null);"];
    [runtime shutdown];
    
    NSMutableArray *exceptions = [NSMutableArray array];
    runtime = [self runtimeCollectingExceptionsIn:exceptions];
    [runtime evaluateScript:@"CFArrayApplyFunction(NSArray.arrayWithObject(1), CFRangeMake(0, 1), 'abc', null);"];
    [runtime evaluateScript:@"NSMutableArray.arrayWithArray([2, 1]).sortUsingFunction_context(NSDate.date(), null);"];
    XCTAssertEqual([exceptions count], 2, @"%@", exceptions);
    [runtime shutdown];
}

- (void)testRuntimeCallingIntoAnotherRuntime {
    
    FJSRuntime *a = [self runtimeFailingOnExceptions];
    FJSRuntime *b = [self runtimeFailingOnExceptions];
    
    @autoreleasepool {
        // This used to assert, even in release builds.
        [b evaluateScript:@"var o = { get x() { return '' + NSString.stringWithString('hi'); } };"];
        a[@"lookup"] = ^id(void) { return [b[@"o"][@"x"] toObject]; };
        XCTAssertEqualObjects([[a evaluateScript:@"lookup()"] toObject], @"hi");
        XCTAssertNotNil([[a evaluateScript:@"NSDate.date()"] toObject]);
        
        // And these would hand a JSValueRef from one runtime to the other.
        [b evaluateScript:@"var plain = {x: 5}; var rect = CGRectMake(1, 2, 3, 4);"];
        a[@"getPlain"] = ^id(void) { return b[@"plain"]; };
        a[@"getRect"]  = ^id(void) { return b[@"rect"]; };
        XCTAssertEqual([[a evaluateScript:@"getPlain().x"] toInt], 5);
        XCTAssertEqual([[a evaluateScript:@"getRect().size.width"] toInt], 3);
        
        [a evaluateScript:@"function width(r) { return r.size.width; }"];
        XCTAssertEqual([[a callFunctionNamed:@"width" withArguments:@[b[@"rect"]]] toInt], 3);
        XCTAssertEqual([[a[@"width"] callWithArguments:@[b[@"rect"]]] toInt], 3);
        
        a[@"lookup"] = nil;
        a[@"getPlain"] = nil;
        a[@"getRect"] = nil;
        [b evaluateScript:@"o = null; plain = null; rect = null;"];
    }
    
    [a shutdown];
    [b shutdown];
}

- (void)testStructOutlivingItsRuntime {
    
    FJSRuntime *b = [self runtimeFailingOnExceptions];
    
    @autoreleasepool {
        FJSRuntime *a = [self runtimeFailingOnExceptions];
        b[@"r"] = [a evaluateScript:@"CGRectMake(1, 2, 3, 4)"];
        [a shutdown];
    }
    
    [b evaluateScript:@"r.origin.x = 7;"];
    XCTAssertTrue(CGRectEqualToRect([b[@"r"] toCGRect], CGRectMake(7, 2, 3, 4)));
    
    b[@"r"] = nil;
    [b shutdown];
}

- (void)testStoringStructs {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSMutableArray *a = [NSMutableArray arrayWithObject:@1];
    
    @autoreleasepool {
        runtime[@"d"] = d;
        runtime[@"a"] = a;
        [runtime evaluateScript:@"d.r = CGRectMake(1, 2, 3, 4); a[0] = NSMakeRange(5, 6);"];
        runtime[@"d"] = nil;
        runtime[@"a"] = nil;
    }
    
    // These used to be a pointer to memory which was long gone.
    XCTAssertEqualObjects(d, @{@"r": @"{{1, 2}, {3, 4}}"});
    XCTAssertEqualObjects(a, @[@"{5, 6}"]);
    
    [runtime shutdown];
}

- (void)testJavaScriptFunctionAsBlock {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
        caught = exception;
    }];
    
    XCTAssert([[runtime evaluateScript:@"NSPredicate.predicateWithBlock(function(o, b) { return o > 1; }).evaluateWithObject(2);"] toBOOL]);
    XCTAssert(![[runtime evaluateScript:@"NSPredicate.predicateWithBlock(function(o, b) { return o > 1; }).evaluateWithObject(1);"] toBOOL]);
    
    NSArray *sorted = [[runtime evaluateScript:@"NSArray.arrayWithArray([3, 1, 2]).sortedArrayUsingComparator((a, b) => a - b);"] toObject];
    XCTAssert([sorted isEqualToArray:(@[@1, @2, @3])], @"%@", sorted);
    
    // Stopping early, and holding on to stop for longer than we should.
    NSString *s = [[runtime evaluateScript:@"var kept, seen = ''; NSArray.arrayWithArray([1, 2, 3]).enumerateObjectsUsingBlock(function(o, idx, stop) { seen += idx + ':' + stop.value + ' '; stop.value = idx == 1; kept = stop; }); kept.value = false; seen + kept.value;"] toObject];
    XCTAssert([s isEqualToString:@"0:false 1:false false"], @"%@", s);
    
    // Structs, and a property.
    s = [[runtime evaluateScript:@"var ranges = ''; NSString.stringWithString('a bc').enumerateSubstringsInRange_options_usingBlock(NSMakeRange(0, 4), NSStringEnumerationByWords, function(sub, range, enclosing, stop) { ranges += sub + range.location + range.length; }); ranges;"] toObject];
    XCTAssert([s isEqualToString:@"a01bc22"], @"%@", s);
    
    s = [[runtime evaluateScript:@"var ran = ''; var op = NSBlockOperation.blockOperationWithBlock(function() { ran += 'a'; }); op.completionBlock = function() { }; op.start(); ran;"] toObject];
    XCTAssert([s isEqualToString:@"a"], @"%@", s);
    
    // A plain C struct isn't an object.
    XCTAssert([[runtime evaluateScript:@"var ct = 0; CGPathApplyWithBlock(CGPathCreateWithRect(CGRectMake(0, 0, 5, 5), null), function(e) { ct++; '' + e; }); ct;"] toLong] == 5);
    XCTAssertNil(caught);
    
    // Exceptions and bad return values are reported, and the block returns 0.
    s = [[runtime evaluateScript:@"NSPredicate.predicateWithBlock(function(o, b) { throw new Error('oh no'); }).evaluateWithObject(2) + '';"] toObject];
    XCTAssert([s isEqualToString:@"false"], @"%@", s);
    XCTAssert([[caught reason] containsString:@"oh no"], @"%@", caught);
    
    [runtime evaluateScript:@"NSArray.arrayWithArray([3, 1]).sortedArrayUsingComparator(function() { return NSDate.date(); });"];
    XCTAssert([[caught reason] containsString:@"returned from the function"], @"%@", caught);
    
    // Real blocks still work, and so does null when it's allowed.
    caught = nil;
    __block NSInteger callCount = 0;
    runtime[@"b"] = ^{ callCount++; };
    [runtime evaluateScript:@"var o = NSBlockOperation.blockOperationWithBlock(b); o.setCompletionBlock(null); o.start(); o = null;"];
    XCTAssertNil(caught);
    XCTAssert(callCount == 1);
    
    [runtime evaluateScript:@"kept = null; op = null;"];
    [runtime shutdown];
}

- (void)testJavaScriptFunctionAsBlockTypes {
    
    // The signature for a block has the full types for any blocks it takes, so bridgesupport isn't needed for these.
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
        caught = exception;
    }];
    
    __block NSString *result = nil;
    
    runtime[@"numbers"] = ^(double (^b)(BOOL, char, unsigned char, short, unsigned short, int, unsigned int, long, unsigned long, float, double)) {
        result = [NSString stringWithFormat:@"%g", b(YES, -1, 200, -300, 60000, -70000, 4000000000, -5000000000, 6000000000, .5, .25)];
    };
    [runtime evaluateScript:@"numbers(function() { nums = Array.from(arguments).join(' '); return 1.5; });"];
    XCTAssert([result isEqualToString:@"1.5"], @"%@", result);
    result = [runtime[@"nums"] toObject];
    XCTAssert([result isEqualToString:@"true -1 200 -300 60000 -70000 4000000000 -5000000000 6000000000 0.5 0.25"], @"%@", result);
    
    runtime[@"small"] = ^(BOOL (^a)(void), short (^b)(void), unsigned char (^c)(void), float (^d)(void), int (^e)(void), unsigned long (^f)(void)) {
        result = [NSString stringWithFormat:@"%d %d %d %g %d %lu", a(), b(), c(), d(), e(), f()];
    };
    [runtime evaluateScript:@"small(() => true, () => -2, () => 250, () => .5, () => -70000, () => 6000000000);"];
    XCTAssert([result isEqualToString:@"1 -2 250 0.5 -70000 6000000000"], @"%@", result);
    [runtime evaluateScript:@"small(() => {}, () => {}, () => null, () => {}, () => { throw 1; }, () => {});"];
    XCTAssert([result isEqualToString:@"0 0 0 0 0 0"], @"%@", result);
    caught = nil;
    
    // Bigger than what fits in registers, just big enough, and floats.
    runtime[@"structs"] = ^(CGRect (^a)(CGRect, NSRange), NSRange (^b)(void), CGPoint (^c)(void), CGRect (^d)(void)) {
        result = [NSString stringWithFormat:@"%@ %@ %@ %@", NSStringFromRect(a(CGRectMake(1, 2, 3, 4), NSMakeRange(5, 6))), NSStringFromRange(b()), NSStringFromPoint(c()), NSStringFromRect(d())];
    };
    [runtime evaluateScript:@"structs(function(r, range) { r.origin.x = range.length; return r; }, () => NSMakeRange(7, 8), () => CGPointMake(9, 10), () => null);"];
    XCTAssert([result isEqualToString:@"{{6, 2}, {3, 4}} {7, 8} {9, 10} {{0, 0}, {0, 0}}"], @"%@", result);
    XCTAssertNil(caught);
    [runtime evaluateScript:@"structs(() => 5, () => CGPointMake(1, 2), () => 'a', () => NSDate.date());"];
    XCTAssert(caught);
    caught = nil;
    
    runtime[@"others"] = ^(const char *(^a)(const char *), SEL (^b)(SEL), Class (^c)(Class), id (^d)(id), CGColorRef (^e)(CGColorRef)) {
        CGColorRef color = CGColorCreateGenericRGB(1, 0, 0, 1);
        result = [NSString stringWithFormat:@"%s %@ %@ %@ %d", a("abc"), NSStringFromSelector(b(@selector(count))), c([NSArray class]), d(@"x"), e(color) == color];
        CGColorRelease(color);
    };
    [runtime evaluateScript:@"others(s => s + 'd', s => s + ':', c => NSString, o => o + 'y', c => c);"];
    XCTAssert([result isEqualToString:@"abcd count: NSString xy 1"], @"%@", result);
    XCTAssertNil(caught);
    
    // Blocks which take blocks, which take blocks.
    runtime[@"nested"] = ^(void (^a)(void (^)(NSString *))) {
        a(^(NSString *s) { result = s; });
    };
    [runtime evaluateScript:@"nested(function(callback) { callback('nested!'); });"];
    XCTAssert([result isEqualToString:@"nested!"], @"%@", result);
    
    runtime[@"returnsBlock"] = ^(int (^(^a)(void))(int)) {
        result = [NSString stringWithFormat:@"%d", a()(4)];
    };
    [runtime evaluateScript:@"returnsBlock(() => (x => x * 2));"];
    XCTAssert([result isEqualToString:@"8"], @"%@", result);
    XCTAssertNil(caught);
    
    [runtime shutdown];
}

- (void)testJavaScriptFunctionAsBlockLifetime {
    
    __block NSInteger exceptionCount = 0;
    int (^block)(int) = nil;
    __weak id weakBlock = nil;
    
    @autoreleasepool {
        
        FJSRuntime *runtime = [FJSRuntime new];
        [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
            exceptionCount++;
        }];
        
        __block int (^kept)(int) = nil;
        runtime[@"keep"] = ^(int (^b)(int)) { kept = [b copy]; };
        
        // Nothing in JavaScript is holding on to the function.
        [runtime evaluateScript:@"(function() { var base = 10; keep(function(i) { return base + i; }); })();"];
        block = kept;
        weakBlock = kept;
        [runtime garbageCollect];
        [runtime evaluateScript:@"var junk = []; for (var i = 0; i < 100000; i++) { junk.push({a: i}); } junk = null;"];
        [runtime garbageCollect];
        XCTAssert(block(5) == 15);
        
        // Any thread will do, including when the runtime is busy.
        __block int total = 0;
        dispatch_apply(100, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t idx) {
            int i = block((int)idx);
            @synchronized (runtime) {
                total += i;
            }
        });
        XCTAssert(total == 5950, @"%d", total);
        
        // The block gets rid of itself while it's running.
        runtime[@"dropBlock"] = ^{ kept = nil; };
        [runtime evaluateScript:@"keep(function(i) { dropBlock(); return i * 3; });"];
        XCTAssert(kept(4) == 12);
        XCTAssertNil(kept);
        
        [runtime shutdown];
    }
    
    // The runtime is long gone.
    XCTAssert(block(5) == 0);
    XCTAssert(exceptionCount == 0);
    
    block = nil;
    XCTAssertNil(weakBlock);
}

- (void)testConvertingProxyWhichThrows {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSInteger exceptionCount = 0;
    [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
        exceptionCount++;
    }];
    
    FJSValue *v = [runtime evaluateScript:@"new Proxy({}, { ownKeys() { throw 1; } })"];
    XCTAssertNil([v toObject]);
    XCTAssertNil([v toObject]); // The first exception used to still be around, which made this one crash.
    XCTAssert([[v propertyNames] count] == 0);
    
    // And it would be blamed on whatever was evaluated next.
    XCTAssert([[runtime evaluateScript:@"1 + 1"] toInt] == 2);
    XCTAssert(exceptionCount == 0);
    
    [runtime evaluateScript:@"throw new Proxy({}, { ownKeys() { throw 1; } })"];
    XCTAssert(exceptionCount == 1);
    XCTAssert([[runtime evaluateScript:@"1 + 1"] toInt] == 2);
    XCTAssert(exceptionCount == 1);
    
    [runtime shutdown];
}

- (void)testConvertingHugeSparseArray {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    XCTAssertNil([[runtime evaluateScript:@"new Array(4294967295)"] toObject]);
    XCTAssertEqualObjects([[runtime evaluateScript:@"[1, , 'a']"] toObject], (@[@1, [NSNull null], @"a"]));
    
    [runtime shutdown];
}

- (void)testSuite {
    
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.db", [[NSUUID UUID] UUIDString]]];
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime *rt, NSException *exception) {
        caught = exception;
    }];
    
    runtime[@"path"] = path;
    [runtime evaluateScript:@"var R = FJSSuite.rootWithPath(path); R.x = 1; var t = R.makeTable('t'); t.makeTable('u').z = 9;"];
    XCTAssertNil(caught);
    
    // SQLite doesn't have a NaN, and hands back nil for empty data.
    [runtime evaluateScript:@"R.n = NaN; R.d = NSData.data();"];
    XCTAssert(isnan([[runtime evaluateScript:@"R.n"] toDouble]));
    XCTAssertEqualObjects([[runtime evaluateScript:@"R.d"] toObject], [NSData data]);
    XCTAssertNil(caught);
    
    // Sub tables of sub tables need to know who they are.
    [runtime evaluateScript:@"t.subTables()[0].z = 10;"];
    XCTAssert([[runtime evaluateScript:@"t.u.z"] toInt] == 10);
    XCTAssertNil(caught);
    
    // These used to abort.
    [runtime evaluateScript:@"R.r = R;"];
    XCTAssert(caught);
    
    caught = nil;
    [runtime evaluateScript:@"R.subTableWithName('missing').y = 5;"];
    XCTAssert(caught);
    
    caught = nil;
    XCTAssert([[runtime evaluateScript:@"R.x"] toInt] == 1);
    XCTAssertNil(caught);
    
    [runtime evaluateScript:@"R = null; t = null;"]; // Globals can stick around for a bit after shutdown, and then checkForValueLeaks complains.
    
    [runtime shutdown];
    
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
}

- (void)testMutableArraySplice {
    
    NSMutableArray *exceptions = [NSMutableArray array];
    FJSRuntime *runtime = [self runtimeCollectingExceptionsIn:exceptions];
    
    NSDictionary *scripts = @{
        @"a.splice(1, 0, 'x', 'y')":        @"1,x,y,2,3",
        @"a.splice(0, 2, 'x')":             @"x,3",
        @"a.splice(-1)":                    @"1,2",
        @"a.splice()":                      @"1,2,3",
        @"a.splice(1e30, 1e30, 'x')":       @"1,2,3,x",
        @"a.unshift('x', 'y')":             @"x,y,1,2,3",
    };
    
    for (NSString *script in scripts) {
        NSString *fullScript = [NSString stringWithFormat:@"var a = NSMutableArray.arrayWithArray([1, 2, 3]); %@; a.componentsJoinedByString(',')", script];
        XCTAssertEqualObjects([[runtime evaluateScript:fullScript] toObject], [scripts objectForKey:script], @"%@", script);
    }
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"a = NSMutableArray.arrayWithArray([1, 2, 3]); a.splice(0, 2).join()"] toObject], @"1,2");
    XCTAssertEqual([exceptions count], 0, @"%@", exceptions);
    
    // The array shouldn't be changed if something's wrong.
    [runtime evaluateScript:@"a.splice(0, 1, 'x', null);"];
    XCTAssertEqual([exceptions count], 1, @"%@", exceptions);
    XCTAssertEqualObjects([[runtime evaluateScript:@"a.componentsJoinedByString(',')"] toObject], @"3");
    
    [runtime evaluateScript:@"NSMutableArray.array().splice.call([1, 2], 0, 1);"];
    XCTAssertEqual([exceptions count], 2, @"%@", exceptions);
    
    [runtime evaluateScript:@"a = null;"];
    [runtime shutdown];
}

- (void)testDatabaseWithNothingSet {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    @autoreleasepool {
        [runtime evaluateScript:@"var db = FJSDatabase.databaseWithPath(null); db.open();"];
        XCTAssertNil([[runtime evaluateScript:@"db.applicationIDString()"] toObject]);
        XCTAssertEqualObjects([[runtime evaluateScript:@"db.setApplicationIDString('abcd'); db.applicationIDString()"] toObject], @"abcd");
        XCTAssertFalse([[runtime evaluateScript:@"db.setKey(null)"] toBOOL]);
        XCTAssertFalse([[runtime evaluateScript:@"db.rekey(null)"] toBOOL]);
        [runtime evaluateScript:@"db.close(); db = null;"];
    }
    
    [runtime shutdown];
}

- (void)testBlockReturningNil {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"returnNilId"]     = ^id(void) { return nil; };
    runtime[@"returnNilString"] = ^NSString*(void) { return nil; };
    
    XCTAssert([[runtime evaluateScript:@"returnNilId() === null"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"returnNilString() === null"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testBlockReturningTypedObjectIsntOverReleased {
    
    // Block signatures have the class name in them (@"FJSTestClass"), and not just @.
    FJSTestClass *tc = [FJSTestClass new];
    CFTypeRef ref = CFBridgingRetain(tc);
    CFIndex startCount = CFGetRetainCount(ref);
    
    @autoreleasepool {
        FJSRuntime *runtime = [self runtimeFailingOnExceptions];
        runtime[@"giveMeTheThing"] = ^FJSTestClass*(void) { return (__bridge FJSTestClass*)ref; };
        [runtime evaluateScript:@"giveMeTheThing(); null;"];
        [runtime evaluateScript:@"giveMeTheThing(); null;"];
        XCTAssert([[runtime evaluateScript:@"var t = giveMeTheThing(); var same = t.passMyself_(t); t = null; same;"] toBOOL]);
        [runtime shutdown];
    }
    
    XCTAssertEqual(CFGetRetainCount(ref), startCount);
    CFRelease(ref);
}

- (void)testMethodReturningBlock {
    
    __block int callCount = 0;
    FJSBridgeEdgeCases *edge = [FJSBridgeEdgeCases new];
    
    FJSSimpleTestsDeallocHappend = 0;
    @autoreleasepool {
        FJSTestClass *captured = [FJSTestClass new];
        [edge setTestBlock:^{ callCount += [captured passedInt] + 1; }];
    }
    
    @autoreleasepool {
        FJSRuntime *runtime = [self runtimeFailingOnExceptions];
        runtime[@"edge"] = edge;
        [runtime evaluateScript:@"var b = edge.testBlock(); b(); b(); b = null;"];
        [runtime shutdown];
    }
    
    XCTAssertEqual(callCount, 2);
    XCTAssertEqual(FJSSimpleTestsDeallocHappend, 0, @"The block was released out from under its owner");
    
    [edge setTestBlock:nil];
}

- (void)testArrayOutOfBounds {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"a"]     = @[@(1), @(2)];
    runtime[@"empty"] = @[];
    
    XCTAssert([[runtime evaluateScript:@"a[2] === undefined"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"empty[0] === undefined"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"var i = 0; while (a[i] !== undefined) { i++; } i == 2;"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"NSOrderedSet.orderedSetWithObject_('x')[1] === undefined"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testCharNumbersArentBooleans {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"a"] = @[[NSNumber numberWithChar:65], @(YES), @(NO)];
    
    XCTAssert([[runtime evaluateScript:@"a[0] === 65"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"a[1] === true"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"a[2] === false"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testPassingNSNumberAsPrimitive {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssertEqual([[runtime evaluateScript:@"edge.intPlusOne_(NSNumber.numberWithInt_(41))"] toInt], 42);
    XCTAssertEqual([[runtime evaluateScript:@"edge.doublePlusOne_(NSNumber.numberWithDouble_(1.5))"] toDouble], 2.5);
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassSignedIntNumber3(NSNumber.numberWithInt_(3))"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassFloat123(NSNumber.numberWithInt_(123))"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNegativeBOOL(NSNumber.numberWithBool_(false))"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassSignedIntNumber3(FJSTestReturnPassedObject(3))"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNSNumber3(NSNumber.numberWithInt_(3))"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testOverloadedMethodLookupDoesntDependOnCallOrder {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"edge.overloaded_(1)"] toObject], @"one argument");
    XCTAssertEqualObjects([[runtime evaluateScript:@"edge.overloaded()"] toObject], @"no arguments");
    XCTAssertEqualObjects([[runtime evaluateScript:@"edge.overloaded_(1)"] toObject], @"one argument");
    
    [runtime shutdown];
}

- (void)testNilClassReturnValue {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssert([[runtime evaluateScript:@"edge.nilClass() === null"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testClassesInArrays {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    // JS array to native
    XCTAssertEqualObjects([[runtime evaluateScript:@"NSArray.arrayWithArray_([NSString])"] toObject], @[[NSString class]]);
    
    // Native array to JS
    runtime[@"classes"] = @[[NSString class]];
    XCTAssert([[runtime evaluateScript:@"FJSMethodPleasePassNSStringClass(classes[0])"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testBlockInJSArray {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    __block int callCount = 0;
    runtime[@"block"] = ^{ callCount++; };
    
    NSArray *a = [[runtime evaluateScript:@"NSArray.arrayWithArray_([block])"] toObject];
    XCTAssert(FJSInstanceIsBlock([a firstObject]), @"Got %@", [a firstObject]);
    a = nil;
    
    [runtime shutdown];
}

- (void)testSelectorArgumentsAndReturnValues {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    XCTAssert([[runtime evaluateScript:@"edge.selectorIsNull_(null)"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"edge.testSelector() === null"] toBOOL]);
    XCTAssert([[runtime evaluateScript:@"edge.setTestSelector_('foo:bar:'); edge.testSelector() === 'foo:bar:'"] toBOOL]);
    
    [runtime shutdown];
}

- (void)testCFunctionToString {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"'' + FJSTestReturnPassedObject"] toObject], @"FJSTestReturnPassedObject");
    
    [runtime shutdown];
}

- (void)testSetEmptyPropertyName {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    runtime[@"edge"] = [FJSBridgeEdgeCases new];
    
    // It doesn't matter what this does, as long as we don't throw an Objective-C exception through JavaScriptCore.
    FJSValue *v = [runtime evaluateScript:@"try { edge[''] = 1; } catch (e) { } 'still here';"];
    XCTAssertEqualObjects([v toObject], @"still here");
    
    [runtime shutdown];
}

- (void)testExceptionWithUnprintableProperty {
    
    FJSRuntime *runtime = [FJSRuntime new];
    
    __block NSException *caught = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        caught = exception;
    }];
    
    [runtime evaluateScript:@"throw { good: 'yes', bad: Symbol('no'), worse: Object.create(null) };"];
    
    XCTAssert(caught);
    XCTAssertEqualObjects([[caught userInfo] objectForKey:@"good"], @"yes");
    
    [runtime shutdown];
}

- (void)testHasFunctionNamed {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    [runtime evaluateScript:@"function realFunction() { }; var notAFunction = { a: 1 };"];
    
    XCTAssert([runtime hasFunctionNamed:@"realFunction"]);
    XCTAssert([runtime hasFunctionNamed:@"print"]);
    XCTAssertFalse([runtime hasFunctionNamed:@"notAFunction"]);
    XCTAssertFalse([runtime hasFunctionNamed:@"doesntExist"]);
    
    [runtime shutdown];
}

- (void)testSyncOnBackgroundWaits {
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    
    FJSValue *v = [runtime evaluateScript:@"var finished = false; DispatchQueue.syncOnBackground(function () { NSThread.sleepForTimeInterval_(.05); finished = true; }); finished;"];
    XCTAssert([v toBOOL]);
    
    [NSThread sleepForTimeInterval:.2]; // So a failure here doesn't turn into a crash while shutting down.
    
    [runtime shutdown];
}

- (void)testRequirePackageMain {
    
    NSString *dir = [self writeModules:@{
        @"plain/package.json":  @"{\"main\": \"main.js\"}",
        @"plain/main.js":       @"module.exports = 'plain';",
        @"dotted/package.json": @"{\"main\": \"./lib/main.js\"}",
        @"dotted/lib/main.js":  @"module.exports = 'dotted';",
        @"self/package.json":   @"{\"main\": \"./\"}",
        @"self/index.js":       @"module.exports = 'self';",
    }];
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"dir"] = dir;
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/plain')"] toObject], @"plain");
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/dotted')"] toObject], @"dotted");
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/self')"] toObject], @"self");
    
    [runtime shutdown];
}

- (void)testModuleExceptionLineNumber {
    
    NSString *dir = [self writeModules:@{ @"bad.js": @"var a = 1;\nvar b = 2;\nthisDoesntExist();" }];
    
    FJSRuntime *runtime = [FJSRuntime new];
    runtime[@"dir"] = dir;
    
    __block NSString *line = nil;
    [runtime setExceptionHandler:^(FJSRuntime * _Nonnull rt, NSException * _Nonnull exception) {
        line = [[exception userInfo] objectForKey:@"line"];
    }];
    
    [runtime evaluateScript:@"require(dir + '/bad'); null;"];
    XCTAssertEqualObjects(line, @"3");
    
    [runtime shutdown];
}

- (void)testModuleIsOnlyLoadedOnce {
    
    // The same file, required with an absolute path and with two different relative ones.
    NSString *dir = [self writeModules:@{
        @"shared.js":  @"loadCount++;",
        @"one.js":     @"require('./shared');",
        @"sub/two.js": @"require('../shared');",
    }];
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"dir"] = dir;
    
    FJSValue *v = [runtime evaluateScript:@"var loadCount = 0; require(dir + '/shared'); require(dir + '/one'); require(dir + '/sub/two'); loadCount;"];
    XCTAssertEqual([v toInt], 1);
    
    [runtime shutdown];
}

- (void)testCircularRequire {
    
    // Same thing node does: b gets whatever a has exported so far.
    NSString *dir = [self writeModules:@{
        @"a.js": @"exports.early = 'early'; var b = require('./b'); exports.fromB = b.sawEarly; exports.late = 'late';",
        @"b.js": @"var a = require('./a'); exports.sawEarly = a.early; exports.sawLate = a.late; exports.getLate = function() { return a.late; };",
    }];
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"dir"] = dir;
    
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/a').fromB"] toObject], @"early");
    XCTAssert([[runtime evaluateScript:@"require(dir + '/b').sawLate === undefined"] toBOOL]);
    XCTAssertEqualObjects([[runtime evaluateScript:@"require(dir + '/b').getLate()"] toObject], @"late");
    
    [runtime shutdown];
}

- (void)testCachedModuleSurvivesGarbageCollection {
    
    NSString *dir = [self writeModules:@{ @"counter.js": @"var count = 0; exports.next = function() { return ++count; };" }];
    
    FJSRuntime *runtime = [self runtimeFailingOnExceptions];
    runtime[@"dir"] = dir;
    
    for (int i = 1; i <= 20; i++) {
        // Nothing in JS holds onto the module between calls, only our cache does.
        FJSValue *v = [runtime evaluateScript:@"require(dir + '/counter').next()"];
        XCTAssertEqual([v toInt], i);
        [runtime garbageCollect];
        [runtime evaluateScript:@"for (var i = 0; i < 20000; i++) { ({ x: i, y: [i] }); }"];
    }
    
    [runtime shutdown];
}

- (void)xtestClassExtension {
    
    // Note: this is currently failing, and I'm not sure it's something I want to support yet.
    FJSRuntime *runtime = [FJSRuntime new];
    
    FJSValue *u = [runtime evaluateScript:@"class FakeDate extends FJSTestClass { }; var f = new FakeDate(); f.testGetTwelve();"];
    
    XCTAssert([u toInt] == 12);
    
    [runtime shutdown];
    
}


- (void)xtestPerformanceExample {
    // This is an example of a performance test case.
    [self measureBlock:^{
        // Put the code you want to measure the time of here.
    }];
}

@end

NSDictionary * FJSReturnDictionaryThing(void) {
    return @{@"x": @(1), @"y": @(2)};
}

NSArray * FJSReturnArrayOfDictionaries(void) {
    
    NSArray *a = @[ @{@"x": @"eh",
                      @"n": @[@(1), @(2), @(3)]
                    },
                    
                    @{@"x": @"bee",
                      @"n": @[@(4), @(5), @(6)]
                    },
                    @{@"x": @"sea",
                      @"n": @[@(-7.1), @(-8.2), @(-9.3)]
                    },
                    @{@"x": @"dee",
                      @"n": @[@(7), @(8), @(9)]
                    },
                    @{@"x": @"eey",
                      @"n": @[@(700), @(800), @(900)]
                    },
                    
    ];
    
    return a;
    
}

NSString * FJSMethodStringArgStringReturn(NSString *s) {
    return [NSString stringWithFormat:@"!!%@!!", s];
}

NSString * FJSMethodStringStringArgStringReturn(NSString *a, NSString *b) {
    return [NSString stringWithFormat:@"%@.%@", a, b];
}

BOOL FJSMethodPleasePassNSNumber3(NSNumber *n) {
    return [n isKindOfClass:[NSNumber class]] && [n integerValue] == 3;
}


BOOL FJSMethodPleasePassSignedShortNumber3(short n) {
    return n == 3;
}

BOOL FJSMethodPleasePassUnsignedShortNumber3(unsigned short n) {
    return n == 3;
}

BOOL FJSMethodPleasePassSignedIntNumber3(int n) {
    return n == 3;
}

BOOL FJSMethodPleasePassUnsignedIntNumber3(uint n) {
    return n == 3;
}

BOOL FJSMethodPleasePassSignedLongNumber3(long n) {
    return n == 3;
}

BOOL FJSMethodPleasePassUnsignedLongNumber3(unsigned long n) {
    return n == 3;
}

BOOL FJSMethodPleasePassSignedLongLongNumber3(long long n) {
    return n == 3;
}

BOOL FJSMethodPleasePassUnsignedLongLongNumber3(unsigned long long n) {
    return n == 3;
}

BOOL FJSMethodPleasePassCCharM(char c) {
    return c == 'm';
}

BOOL FJSMethodPleasePassFloat123(float f) {
    return FJSEqualFloats(f, 123.0f);
}

BOOL FJSMethodPleasePassDouble123(double d) {
    return FJSEqualFloats(d, 123.0);
}

BOOL FJSMethodPleasePassDataUsingEncodingAllowLossyConversionSelector(SEL selector) {
    return @selector(dataUsingEncoding:allowLossyConversion:) == selector;
}

BOOL FJSMethodPleasePassUnsignedCCharM(unsigned char c) {
    return c == 'm';
}

BOOL FJSMethodPleasePassPositiveBOOL(BOOL b) {
    return b;
}

BOOL FJSMethodPleasePassNegativeBOOL(BOOL b) {
    return !b;
}


BOOL FJSMethodNegateBOOL(BOOL b) {
    return !b;
}


BOOL FJSMethodPleasePassNSStringClass(Class c) {
    return c == [NSString class];
}

BOOL FJSMethodPleasePassDataUsingEncodingAllowLossyConversionSelectorAndCharM(SEL selector, char c) {
    return @selector(dataUsingEncoding:allowLossyConversion:) == selector && c == 'm';
}

NSDictionary * FJSMethodReturnNSDictionary(void) {
    return @{@"theKey": @(42)};
}

BOOL FJSMethodCheckNSDictionary(NSDictionary *d) {
    NSNumber *n = [d objectForKey:@"theKey"];
    return [n isKindOfClass:[NSNumber class]] && [n integerValue] == 42;
}

char FJSTestAddSignedChar(char c) {
    return c + 1;
}


unsigned char FJSTestAddUnsignedChar(char c) {
    return c + 1;
}

id FJSTestReturnNil(void) {
    return nil;
}

id FJSTestReturnPassedObject(id o) {
    return o;
}

BOOL FJSTestPassNil(id o) {
    return o == nil;
}

void FJSThrowException(void) {
    @throw [NSException exceptionWithName:NSGenericException reason:FJSTestExceptionReason userInfo:nil];
}

void FJSReturnVoid(void) {
    ;
}

void FJSXAssert(BOOL b) {
    id self = @"LOL";
    XCTAssert(b);
    XCTAssert(self); // shhh clang sa.
}

















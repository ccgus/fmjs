#import "FJSRuntimeCallbacks.h"
#import "FJS.h"
#import "FJSPrivate.h"
#import <objc/runtime.h>
#import <dlfcn.h>


static void FJS_initialize(JSContextRef ctx, JSObjectRef object);
static void FJS_finalize(JSObjectRef object);
JSValueRef FJS_getProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyNameJS, JSValueRef *exception);
static bool FJS_setProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyNameJS, JSValueRef value, JSValueRef* exception);
static bool FJS_hasProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyName);
static JSObjectRef FJS_callAsConstructor(JSContextRef ctx, JSObjectRef constructor, size_t argumentCount, const JSValueRef arguments[], JSValueRef* exception);
static JSValueRef FJS_callAsFunction(JSContextRef ctx, JSObjectRef functionJS, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception);
static JSValueRef FJS_convertToType(JSContextRef ctx, JSObjectRef object, JSType type, JSValueRef* exception);
static bool FJS_deleteProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyName, JSValueRef* exception);
static void FJS_getPropertyNames(JSContextRef ctx, JSObjectRef object, JSPropertyNameAccumulatorRef propertyNames);
static bool FJS_hasInstance(JSContextRef ctx, JSObjectRef constructor, JSValueRef possibleInstance, JSValueRef* exception);

static JSValueRef FJSPrototypeForOBJCInstance(JSContextRef ctx, id instance, NSString *name);
static JSValueRef FJSToString(JSContextRef ctx, JSObjectRef function, JSObjectRef object, size_t argumentCount, const JSValueRef arguments[], JSValueRef* exception);

// Is this an array style lookup (foo[12]) on something with a count? If so, index gets set to NSNotFound when it's out of bounds.
// objectAtIndexedSubscript: throws for those, and an Objective-C exception can't be allowed to unwind through JavaScriptCore.
static BOOL FJSIsIndexedLookup(id object, NSString *propertyName, NSUInteger *index) {
    
    if (!([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSOrderedSet class]]) || !FJSStringIsNumber(propertyName)) {
        return NO;
    }
    
    NSUInteger idx = [propertyName integerValue];
    *index = idx < [object count] ? idx : NSNotFound;
    
    return YES;
}

// Objective-C exceptions can't be allowed to unwind through JavaScriptCore, so they're turned into JavaScript exceptions.
static void FJSSetJSException(JSContextRef ctx, JSValueRef *exception, NSString *message) {
    
    if (!exception) {
        return;
    }
    
    JSStringRef string = JSStringCreateWithCFString((__bridge CFStringRef)(message ? message : @"Unknown exception"));
    JSValueRef messageValue = JSValueMakeString(ctx, string);
    JSStringRelease(string);
    
    *exception = JSObjectMakeError(ctx, 1, &messageValue, NULL);
}

static void FJSSetJSExceptionFromNSException(JSContextRef ctx, JSValueRef *exception, NSException *e) {
    FJSSetJSException(ctx, exception, [NSString stringWithFormat:@"%@ %@", [e name], [e reason]]);
}

// JSObjectCopyPropertyNames includes whatever is enumerable on the prototypes, and doesn't say when a Proxy throws. Object.keys() does the right thing for both.
static NSArray<NSString *> *FJSOwnPropertyNames(JSContextRef ctx, JSObjectRef object, JSValueRef *exception) {
    
    JSStringRef objectKey = JSStringCreateWithUTF8CString("Object");
    JSStringRef keysKey   = JSStringCreateWithUTF8CString("keys");
    JSStringRef lengthKey = JSStringCreateWithUTF8CString("length");
    
    NSMutableArray *names = nil;
    
    JSValueRef constructor = JSObjectGetProperty(ctx, JSContextGetGlobalObject(ctx), objectKey, exception);
    JSObjectRef constructorObject = !*exception ? JSValueToObject(ctx, constructor, exception) : NULL;
    JSValueRef keysFunction = constructorObject ? JSObjectGetProperty(ctx, constructorObject, keysKey, exception) : NULL;
    JSObjectRef keysFunctionObject = keysFunction && !*exception ? JSValueToObject(ctx, keysFunction, exception) : NULL;
    
    JSValueRef arguments[] = { object };
    JSValueRef keys = keysFunctionObject ? JSObjectCallAsFunction(ctx, keysFunctionObject, constructorObject, 1, arguments, exception) : NULL;
    JSObjectRef keysArray = keys && !*exception ? JSValueToObject(ctx, keys, exception) : NULL;
    
    if (keysArray) {
        
        names = [NSMutableArray array];
        double length = JSValueToNumber(ctx, JSObjectGetProperty(ctx, keysArray, lengthKey, NULL), NULL);
        
        for (unsigned int idx = 0; idx < length; idx++) {
            JSStringRef name = JSValueToStringCopy(ctx, JSObjectGetPropertyAtIndex(ctx, keysArray, idx, NULL), NULL);
            if (name) {
                [names addObject:(NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, name))];
                JSStringRelease(name);
            }
        }
    }
    
    JSStringRelease(objectKey);
    JSStringRelease(keysKey);
    JSStringRelease(lengthKey);
    
    return names;
}

// {forKey: 'k'}, and not something like an array, a function, or an Objective-C object.
static BOOL FJSIsPlainJSObject(FJSValue *value) {
    
    if (![value isJSNative]) {
        return NO;
    }
    
    JSContextRef ctx = [[value runtime] contextRef];
    JSValueRef ref   = [value JSValueRef];
    
    return ref && JSValueIsObject(ctx, ref) && !JSValueIsArray(ctx, ref) && ![value isJSFunction];
}

static BOOL FJSIsCollection(id object) {
    return [object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSSet class]] || [object isKindOfClass:[NSOrderedSet class]];
}

// Dictionaries and NSUserDefaults return nil from valueForKey: for keys they've never heard of, and collections return a collection with nothing useful in it.
// So was there really something there, or was it just being polite?
static BOOL FJSKeyWasFound(id object, NSString *key, id value) {
    
    if (value && FJSIsCollection(object) && FJSIsCollection(value)) {
        for (id item in value) {
            if (item != [NSNull null]) {
                return YES;
            }
        }
        return NO;
    }
    
    if (value) {
        return YES;
    }
    
    // It could be an instance variable which happens to be nil.
    NSString *capitalizedKey = [key length] ? [[[key substringToIndex:1] uppercaseString] stringByAppendingString:[key substringFromIndex:1]] : key;
    for (NSString *name in @[key, [@"_" stringByAppendingString:key], [@"is" stringByAppendingString:capitalizedKey], [@"_is" stringByAppendingString:capitalizedKey]]) {
        if (class_getInstanceVariable([object class], [name UTF8String])) {
            return YES;
        }
    }
    
    return NO;
}

@implementation FJSRuntime (JSCallbacks)


- (void)setupJSCallbacks {
    
    JSClassDefinition COSGlobalClassDefinition  = kJSClassDefinitionEmpty;
    COSGlobalClassDefinition.className          = "FMJSClass";
    COSGlobalClassDefinition.initialize         = FJS_initialize;
    COSGlobalClassDefinition.finalize           = FJS_finalize;
    COSGlobalClassDefinition.hasProperty        = FJS_hasProperty; // If we don't have this, getProperty gets called twice.
    COSGlobalClassDefinition.getProperty        = FJS_getProperty;
    COSGlobalClassDefinition.setProperty        = FJS_setProperty;
    COSGlobalClassDefinition.deleteProperty     = FJS_deleteProperty;
    COSGlobalClassDefinition.getPropertyNames   = FJS_getPropertyNames;
    
    COSGlobalClassDefinition.callAsFunction     = FJS_callAsFunction;
    COSGlobalClassDefinition.callAsConstructor  = FJS_callAsConstructor;
    COSGlobalClassDefinition.hasInstance        = FJS_hasInstance;
    
    COSGlobalClassDefinition.convertToType      = FJS_convertToType;
    
    [self setGlobalClass:JSClassCreate(&COSGlobalClassDefinition)];
}



- (void)initializeJSObjectRef:(JSObjectRef)object {
    
}



- (BOOL)object:(FJSValue*)objectValue hasProperty:(NSString *)propertyName {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    if ([propertyName isEqualToString:@"toString"]) {
        return YES; // Everything we wrap can describe itself; see getProperty.
    }
    
    if ([objectValue isInstance]) {
        
        id objectValueInstance = [objectValue instance];
        
        if ([objectValueInstance respondsToSelector:@selector(hasFJSValueForKeyedSubscript:inRuntime:)]) {
            if ([objectValueInstance hasFJSValueForKeyedSubscript:propertyName inRuntime:self]) {
                return YES;
            }
        }
        
        // Only return true on finds, because otherwise we'll miss things like objectForKey: and objectAtIndex:
        if ([objectValueInstance respondsToSelector:@selector(objectForKeyedSubscript:)]) {
            if ([objectValueInstance objectForKeyedSubscript:propertyName]) {
                return YES;
            }
        }
        
        NSUInteger index;
        if (FJSIsIndexedLookup(objectValueInstance, propertyName, &index)) {
            return index != NSNotFound;
        }
        
        if (FJSStringIsNumber(propertyName) && [objectValueInstance respondsToSelector:@selector(objectAtIndexedSubscript:)]) {
            if ([objectValueInstance objectAtIndexedSubscript:[propertyName integerValue]]) {
                return YES;
            }
        }
        
        
//        if ([propertyName isEqualToString:@"Symbol.toPrimitive"]) {
//            return ([objectValueInstance isKindOfClass:[NSNumber class]] || [objectValueInstance isKindOfClass:[NSString class]]);
//        }
    }
    
    if ([objectValue isInstance]) {
        
        FJSSymbol *symbol = [FJSSymbol symbolForName:propertyName inObject:[objectValue instance]];
        
        if (symbol) {
            return YES;
        }
        
        if ([propertyName isEqualToString:@"toJSON"]) {
            
            id instance = [objectValue instance];
            
            if ([instance isKindOfClass:[NSArray class]] ||
                [instance isKindOfClass:[NSDictionary class]] ||
                [instance isKindOfClass:[NSString class]] ||
                [instance isKindOfClass:[NSNumber class]] ||
                [instance isKindOfClass:[NSNull class]]) {
                return YES;
            }
            
            return NO;
            
        }
        
        if ([propertyName isEqualToString:@"Symbol.iterator"]) {
            if ([[objectValue instance] isKindOfClass:[NSArray class]]) {
                return YES;
            }
            return NO;
        }
        
        if (![propertyName isEqualToString:@"Symbol.toPrimitive"]) {
            @try {
                [[objectValue instance] valueForKey:propertyName];
                return YES;
            } @catch (NSException *exception) {
                ;// pass
            }
            
            if ([FJSSymbol symbolForSelectorFirstPart:propertyName inObject:[objectValue instance]]) {
                return YES;
            }
        }
    }
    
    if ([objectValue isClass]) {
        
        FJSSymbol *symbol = [FJSSymbol symbolForName:propertyName inObject:[objectValue rtClass]];
        
        if (symbol) {
            return YES;
        }
        
        if ([FJSSymbol symbolForSelectorFirstPart:propertyName inObject:[objectValue rtClass]]) {
            return YES;
        }
        
        // JS asks about all sorts of things we don't have (Symbol.hasInstance for instanceof, for one). That's a no, not an error.
    }
    
    
    if ([objectValue isStruct]) {
        
        FJSSymbol *structSym = [objectValue symbol];
        FMAssert(structSym);
        
        NSString *name = [structSym structName];
        
        FJSSymbol *structInfoSym = [FJSSymbol symbolForName:name];
        
        return [structInfoSym structFieldNamed:propertyName] != nil;
    }
    
    FJSSymbol *symbol = [FJSSymbol symbolForName:propertyName];
    
    if (symbol) {
        return YES;
    }
    
    /*
    if ([propertyName isEqualToString:@"prototype"] && [objectValue isClass]) {
        return YES;
    }
    */
    
    id object = [objectValue isInstance] ? [objectValue toObject] : nil;
    if ([object isKindOfClass:[NSString class]] || [object isKindOfClass:[NSArray class]]) {
        // special case bridging of NSString & NSArray w/ JS functions
        
        if (FJSPrototypeForOBJCInstance([self contextRef], object, propertyName)) {
            return YES;
        }
        
        if ([object isKindOfClass:[NSArray class]]) {
            if ([propertyName isEqualToString:@"length"]) {
                return YES;
            }
        }
    }
    
    return NO;
}



static JSValueRef FJSToString(JSContextRef ctx, JSObjectRef function, JSObjectRef object, size_t argumentCount, const JSValueRef arguments[], JSValueRef* exception)
{
    // Same string you'd get from "" + obj, so toString() and string coercion agree.
    FJSRuntime *runtime = [FJSRuntime runtimeInContext:ctx];
    FJSValue *valueFromJSObject = [FJSValue valueWithJSValueRef:object inRuntime:runtime];
    
    @try {
        return [runtime convertObject:valueFromJSObject toType:kJSTypeString exception:exception];
    }
    @catch (NSException *e) {
        FJSSetJSExceptionFromNSException(ctx, exception, e);
        return JSValueMakeUndefined(ctx);
    }
}

static JSValueRef FJSToJSON(JSContextRef ctx, JSObjectRef function, JSObjectRef object, size_t argumentCount, const JSValueRef arguments[], JSValueRef* exception)
{
    
    if (argumentCount < 1) {
        return JSValueMakeBoolean(ctx, false);
    }
    
    FJSRuntime *runtime = [FJSRuntime runtimeInContext:ctx];
    FJSValue *valueFromJSObject = [FJSValue valueWithJSValueRef:object inRuntime:runtime];
    
    id objectUnwrapped = [valueFromJSObject instance];
    
    // FIXME: look at the arguments - is it a string prefix or something?
    
    if ([objectUnwrapped isKindOfClass:[NSString class]] ||
        [objectUnwrapped isKindOfClass:[NSNumber class]]) {
        return [valueFromJSObject nativeJSValueRef];
    }
    
    // FIXME: document that NSNull is converted to null on JSON serialization
    if ([objectUnwrapped isKindOfClass:[NSNull class]]) {
        return JSValueMakeNull(ctx);
    }
    
    // toJSON can be called on anything, so isValidJSONObject: gets to decide.
    if (![NSJSONSerialization isValidJSONObject:objectUnwrapped]) {
        
        NSString *reason = [NSString stringWithFormat:@"Could not convert object to JSON: %@", objectUnwrapped];
        
        NSException *e = [NSException exceptionWithName:@"toJSONException" reason:reason userInfo:nil];
        
        if (exception) {
            *exception = FJSNativeObjectToJSValue(e, ctx);
        }
        
        return JSValueMakeUndefined(ctx);
    }
    
    NSError *error = nil;
    NSData *jsonData = nil;
    
    if (@available(macOS 10.15, *)) {
        jsonData = [NSJSONSerialization dataWithJSONObject:objectUnwrapped
                                                   options:NSJSONWritingWithoutEscapingSlashes
                                                     error:&error];
    }
    
    if (!jsonData) {
        
        NSString *reason = [NSString stringWithFormat:@"%@", error ? [error localizedDescription] : @"Unavailable JSON API"];
        
        NSException *e = [NSException exceptionWithName:@"toJSONException" reason:reason userInfo:nil];
        
        if (exception) {
            *exception = FJSNativeObjectToJSValue(e, ctx);
        }
        
        return JSValueMakeUndefined(ctx);
    }
    
    // This is a silly way to do the conversion, but until I've got a full stack of NS to JSValueRef conversions, it's quick and easy and works.
    NSString *s = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
    JSStringRef jsString = JSStringCreateWithUTF8CString([s UTF8String]);
    JSValueRef jsv = JSValueMakeFromJSONString(ctx, jsString);
    JSStringRelease(jsString);

    return jsv;

}


// `next` callback for the iterator returned by FJSArraySymbolIteratorFactory.
// State (_arr, _idx) is stashed as DontEnum properties on the iterator itself, which
// `thisObject` points to. Reads route through JSObjectGetPropertyAtIndex so the existing
// NSArray subscript path (FJSStringIsNumber + objectAtIndexedSubscript:) handles wrapping.
static JSValueRef FJSArrayIteratorNext(JSContextRef ctx, JSObjectRef function, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception) {
    
    JSValueRef lookupException = NULL; // Not every caller of ours gives us somewhere to put these.

    JSStringRef arrKey    = JSStringCreateWithUTF8CString("_arr");
    JSStringRef idxKey    = JSStringCreateWithUTF8CString("_idx");
    JSStringRef valueKey  = JSStringCreateWithUTF8CString("value");
    JSStringRef doneKey   = JSStringCreateWithUTF8CString("done");
    JSStringRef lengthKey = JSStringCreateWithUTF8CString("length");

    JSValueRef arrVal  = JSObjectGetProperty(ctx, thisObject, arrKey, &lookupException);
    JSValueRef idxVal  = JSObjectGetProperty(ctx, thisObject, idxKey, &lookupException);
    JSObjectRef arrObj = (arrVal && JSValueIsObject(ctx, arrVal)) ? JSValueToObject(ctx, arrVal, &lookupException) : NULL;
    
    if (!arrObj || lookupException) { // var next = iterator.next; next();
    
        JSStringRelease(arrKey);
        JSStringRelease(idxKey);
        JSStringRelease(valueKey);
        JSStringRelease(doneKey);
        JSStringRelease(lengthKey);
        
        FJSSetJSException(ctx, exception, @"next() was called on something that isn't an array iterator");
        return JSValueMakeUndefined(ctx);
    }
    
    double idx         = JSValueToNumber(ctx, idxVal, exception);

    JSValueRef lenVal = JSObjectGetProperty(ctx, arrObj, lengthKey, exception);
    double len        = JSValueToNumber(ctx, lenVal, exception);

    JSObjectRef result = JSObjectMake(ctx, NULL, NULL);

    if (idx < len) {
        JSValueRef item = JSObjectGetPropertyAtIndex(ctx, arrObj, (unsigned)idx, exception);
        JSObjectSetProperty(ctx, result, valueKey, item, kJSPropertyAttributeNone, exception);
        JSObjectSetProperty(ctx, result, doneKey, JSValueMakeBoolean(ctx, false), kJSPropertyAttributeNone, exception);
        JSObjectSetProperty(ctx, thisObject, idxKey, JSValueMakeNumber(ctx, idx + 1), kJSPropertyAttributeNone, exception);
    }
    else {
        JSObjectSetProperty(ctx, result, valueKey, JSValueMakeUndefined(ctx), kJSPropertyAttributeNone, exception);
        JSObjectSetProperty(ctx, result, doneKey, JSValueMakeBoolean(ctx, true), kJSPropertyAttributeNone, exception);
    }

    JSStringRelease(arrKey);
    JSStringRelease(idxKey);
    JSStringRelease(valueKey);
    JSStringRelease(doneKey);
    JSStringRelease(lengthKey);

    return result;
}


// Returned from `arr[Symbol.iterator]` when `arr` wraps an NSArray. Invoked as `arr[Symbol.iterator]()`
// so JSC sets `thisObject` to the array; we capture it on a fresh iterator object alongside an index.
static JSValueRef FJSArraySymbolIteratorFactory(JSContextRef ctx, JSObjectRef function, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception) {

    JSObjectRef iterator = JSObjectMake(ctx, NULL, NULL);

    JSStringRef arrKey = JSStringCreateWithUTF8CString("_arr");
    JSObjectSetProperty(ctx, iterator, arrKey, thisObject, kJSPropertyAttributeDontEnum, exception);
    JSStringRelease(arrKey);

    JSStringRef idxKey = JSStringCreateWithUTF8CString("_idx");
    JSObjectSetProperty(ctx, iterator, idxKey, JSValueMakeNumber(ctx, 0), kJSPropertyAttributeDontEnum, exception);
    JSStringRelease(idxKey);

    JSStringRef nextKey = JSStringCreateWithUTF8CString("next");
    JSObjectRef nextFn  = JSObjectMakeFunctionWithCallback(ctx, nextKey, &FJSArrayIteratorNext);
    JSObjectSetProperty(ctx, iterator, nextKey, nextFn, kJSPropertyAttributeDontEnum, exception);
    JSStringRelease(nextKey);

    return iterator;
}


// JavaScript's versions of splice and unshift start by writing past the end of the array when they need to make it bigger, and NSMutableArray doesn't go for that.
static JSValueRef FJSReplaceObjectsInArray(JSContextRef ctx, JSObjectRef thisObject, BOOL isSplice, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception) {
    
    FJSRuntime *runtime   = [FJSRuntime runtimeInContext:ctx];
    FJSValue *arrayValue  = [FJSValue valueWithJSValueRef:thisObject inRuntime:runtime];
    NSMutableArray *array = [arrayValue isInstance] && ![arrayValue isJSNative] ? [arrayValue instance] : nil;
    
    if (![array isKindOfClass:[NSMutableArray class]]) {
        FJSSetJSException(ctx, exception, @"This needs to be called on an NSMutableArray");
        return JSValueMakeUndefined(ctx);
    }
    
    @try {
        
        size_t firstItem = isSplice ? 2 : 0;
        NSMutableArray *items = [NSMutableArray array];
        for (size_t i = firstItem; i < argumentCount; i++) {
            id item = [[FJSValue valueWithJSValueRef:arguments[i] inRuntime:runtime] toObjectForStorage];
            if (!item) {
                FJSSetJSException(ctx, exception, @"null and undefined can't be put in an NSMutableArray. Try using NSNull.null()");
                return JSValueMakeUndefined(ctx);
            }
            [items addObject:item];
        }
        
        // Converting the arguments can run scripts, so don't look at the array until that's done.
        double startArg    = isSplice && argumentCount > 0 ? JSValueToNumber(ctx, arguments[0], exception) : 0;
        double deleteArg   = isSplice && argumentCount > 1 ? JSValueToNumber(ctx, arguments[1], exception) : 0;
        if (exception && *exception) {
            return JSValueMakeUndefined(ctx);
        }
        
        double count = [array count];
        startArg     = FJSIsNaN(startArg) ? 0 : trunc(startArg);
        startArg     = startArg < 0 ? MAX(count + startArg, 0) : MIN(startArg, count);
        deleteArg    = FJSIsNaN(deleteArg) ? 0 : trunc(deleteArg);
        if (isSplice && argumentCount == 1) {
            deleteArg = count;
        }
        deleteArg    = MIN(MAX(deleteArg, 0), count - startArg);
        
        NSRange range    = NSMakeRange(startArg, deleteArg);
        NSArray *removed = [array subarrayWithRange:range];
        [array replaceObjectsInRange:range withObjectsFromArray:items];
        
        if (!isSplice) {
            return JSValueMakeNumber(ctx, [array count]);
        }
        
        JSObjectRef removedJSArray = JSObjectMakeArray(ctx, 0, NULL, exception);
        unsigned int idx = 0;
        for (id object in removed) {
            JSValueRef jsValue = FJSNativeObjectToJSValue(object, ctx);
            if (!jsValue) {
                jsValue = [[FJSValue valueWithInstance:(__bridge CFTypeRef)object inRuntime:runtime] JSValueRef];
            }
            JSObjectSetPropertyAtIndex(ctx, removedJSArray, idx++, jsValue, exception);
        }
        
        return removedJSArray;
    }
    @catch (NSException *e) {
        FJSSetJSExceptionFromNSException(ctx, exception, e);
        return JSValueMakeUndefined(ctx);
    }
}

static JSValueRef FJSArraySplice(JSContextRef ctx, JSObjectRef function, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception) {
    return FJSReplaceObjectsInArray(ctx, thisObject, YES, argumentCount, arguments, exception);
}

static JSValueRef FJSArrayUnshift(JSContextRef ctx, JSObjectRef function, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception) {
    return FJSReplaceObjectsInArray(ctx, thisObject, NO, argumentCount, arguments, exception);
}

- (JSValueRef)getProperty:(NSString*)propertyName inObject:(FJSValue*)valueFromJSObject exception:(JSValueRef *)exception {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    if ([propertyName isEqualToString:@"toString"]) {
        JSStringRef toStringFunctionName = JSStringCreateWithCFString(CFSTR("toString"));
        JSObjectRef toStringFunction = JSObjectMakeFunctionWithCallback([self jsContext], toStringFunctionName, &FJSToString);
        JSStringRelease(toStringFunctionName);
        return toStringFunction;
    }
    
    if ([propertyName isEqualToString:@"Symbol.toStringTag"]/* || [propertyName isEqualToString:@"Symbol.toPrimitive"]*/) {
        // This can be used in a debugger.
        return [valueFromJSObject toJSString];
    }

    if ([propertyName isEqualToString:@"Symbol.iterator"]) {
        if ([valueFromJSObject isInstance] && [[valueFromJSObject toObject] isKindOfClass:[NSArray class]]) {
            JSStringRef name = JSStringCreateWithUTF8CString("[Symbol.iterator]");
            JSObjectRef factory = JSObjectMakeFunctionWithCallback([self jsContext], name, &FJSArraySymbolIteratorFactory);
            JSStringRelease(name);
            return factory;
        }
        return JSValueMakeUndefined([self jsContext]);
    }
    
    if ([propertyName isEqualToString:@"toJSON"]) {
        JSStringRef toJSONFunctionName = JSStringCreateWithCFString(CFSTR("toJSON"));
        JSObjectRef toJSONFunction = JSObjectMakeFunctionWithCallback([self jsContext], toJSONFunctionName, &FJSToJSON);
        JSStringRelease(toJSONFunctionName);
        return toJSONFunction;
    }
    
    // FIXME: package this up in FJSValue, or maybe some other function?
    // Hey, let's look for keyed subscripts!
    if ([valueFromJSObject isInstance]) {
        
        id objectUnwrapped = [valueFromJSObject toObject];
        id objcSubscriptedObjectToReturn = nil;
        
        if ([[valueFromJSObject instance] isKindOfClass:[FJSPointer class]]) {
            objectUnwrapped = [valueFromJSObject instance]; // toObject is what the pointer is pointing to.
        }
        
        if ([objectUnwrapped respondsToSelector:@selector(FJSValueForKeyedSubscript:inRuntime:)]) {
            FJSValue *v = [objectUnwrapped FJSValueForKeyedSubscript:propertyName inRuntime:self];
            if (v) {
                return [[v valueForUseInRuntime:self] JSValueRef];
            }
        }
        
        if (!objcSubscriptedObjectToReturn && [objectUnwrapped respondsToSelector:@selector(objectForKeyedSubscript:)]) {
            objcSubscriptedObjectToReturn = [objectUnwrapped objectForKeyedSubscript:propertyName];
        }
        
        NSUInteger index;
        if (!objcSubscriptedObjectToReturn && FJSIsIndexedLookup(objectUnwrapped, propertyName, &index) && index == NSNotFound) {
            return JSValueMakeUndefined([self contextRef]);
        }
        
        if (!objcSubscriptedObjectToReturn && FJSStringIsNumber(propertyName) && [objectUnwrapped respondsToSelector:@selector(objectAtIndexedSubscript:)]) {
            objcSubscriptedObjectToReturn = [objectUnwrapped objectAtIndexedSubscript:[propertyName integerValue]];
        }
        
        // FIXME: How are we going to add Symbol.toPrimitive to classes? maybe add a FMJSSymbolToPrimitive:(NSString*)hint to classes that want it?
        // Symbol.toPrimitive needs to be a function, undefined, or null
        // https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toPrimitive
        /*
        if ([propertyName isEqualToString:@"Symbol.toPrimitive"]) {
            if ([objectUnwrapped isKindOfClass:[NSNumber class]] || [objectUnwrapped isKindOfClass:[NSString class]]) {
                
                FJSValue *v = self[@"FMJSSymbolToPrimative"];
                FMAssert(v);
                return [v JSValueRef];
                
                //objcSubscriptedObject = objectUnwrapped;
            }
            else {
                FMAssert(NO); // What else are we tryign to conver to a primative?
            }
        }*/
        
        if ([objectUnwrapped isKindOfClass:[NSMutableArray class]] && ([propertyName isEqualToString:@"splice"] || [propertyName isEqualToString:@"unshift"])) {
            JSStringRef name = JSStringCreateWithCFString((__bridge CFStringRef)propertyName);
            JSObjectRef f = JSObjectMakeFunctionWithCallback([self contextRef], name, [propertyName isEqualToString:@"splice"] ? &FJSArraySplice : &FJSArrayUnshift);
            JSStringRelease(name);
            return f;
        }
        
        if ([objectUnwrapped isKindOfClass:[NSString class]] || [objectUnwrapped isKindOfClass:[NSArray class]]) {
            // special case bridging of NSString & NSArray w/ JS functions
            
            JSValueRef jsPropertyValue = FJSPrototypeForOBJCInstance([self contextRef], objectUnwrapped, propertyName);
            if (jsPropertyValue) {
                return jsPropertyValue;
            }
            
            if ([objectUnwrapped isKindOfClass:[NSArray class]]) {
                // special case this property.
                if ([propertyName isEqualToString:@"length"]) {
                    return JSValueMakeNumber([self contextRef], [objectUnwrapped count]);
                }
            }
        }
        
        
        
        
        
        
        if (objcSubscriptedObjectToReturn) {
            
            JSValueRef subscriptedJSValue = nil;
            subscriptedJSValue = FJSNativeObjectToJSValue(objcSubscriptedObjectToReturn, [self contextRef]); // Check and see if we can convert objc numbers, strings, or NSNulls to native js types.
            if (!subscriptedJSValue) { // OK, we don't have a JS native type, so we'll wrap it up as it is.
                FJSValue *value = [FJSValue valueWithInstance:(__bridge CFTypeRef)(objcSubscriptedObjectToReturn) inRuntime:self];
                subscriptedJSValue = [value JSValueRef];
                // We were doing this, which does a +1 on the value. But… that's a leak, right?
                // subscriptedJSValue = [self newJSValueForWrapper:value];
            }
            return subscriptedJSValue;
        }
        
    }
    
    if ([valueFromJSObject isStruct]) {
        
        FJSValue *value = [valueFromJSObject valueFromStructFieldNamed:propertyName];
        
        return [value JSValueRef];
    }
    
    
    id objectLookup = ([valueFromJSObject isInstance] || [valueFromJSObject isClass]) ? [valueFromJSObject instance] : nil;
    
    FJSSymbol *sym = [FJSSymbol symbolForName:propertyName inObject:objectLookup];
    
    if (sym) {
        
        if ([[sym symbolType] isEqualToString:@"function"] || [[sym symbolType] isEqualToString:@"method"]) {
            
            FJSValue *value = [FJSValue valueWithSymbol:sym inRuntime:self];
            
            JSValueRef jsValue = [self newJSValueForWrapper:value];
            
            return jsValue;
        }
        else if ([[sym symbolType] isEqualToString:@"class"]) {
            
            Class class = NSClassFromString(propertyName);
            assert(class);
            
            FJSValue *value = [FJSValue valueWithSymbol:sym inRuntime:self];
            
            [value setClass:class];
            
            return [value JSValueRef];
        }
        else if ([[sym symbolType] isEqualToString:@"enum"]) {
            return JSValueMakeNumber([self contextRef], [[sym runtimeValue] doubleValue]);
        }
        else if ([[sym symbolType] isEqualToString:@"constant"]) {
            
            // Grab symbol
            void *dlsymbol = dlsym(RTLD_DEFAULT, [propertyName UTF8String]);
            
            if (!dlsymbol) {
                // It's in the bridgesupport file, but not on this version of the OS.
                return JSValueMakeUndefined([self contextRef]);
            }
            else {
                
                char constantType = [[sym runtimeType] length] ? [[sym runtimeType] characterAtIndex:0] : 0;
                
                if ((constantType == _C_ID || constantType == _C_PTR) && !*(void **)dlsymbol) {
                    return JSValueMakeNull([self contextRef]);
                }
                
                FJSValue *value = [FJSValue valueWithConstantPointer:dlsymbol withSymbol:sym inRuntime:self];
                
                if (!value) {
                    return JSValueMakeUndefined([self contextRef]);
                }
                
                if (FJSTypeEncodingIsNumeric(constantType)) {
                    return [value JSValueRef]; // This is a real JS number, so that things like === work.
                }
                
                JSValueRef jsValue = [self newJSValueForWrapper:value];
                
                return jsValue;
                
            }
        }
    }
    
    // d.setObject('v', {forKey: 'k'}). There isn't a method named setObject, but there's at least one that starts with it.
    FJSSymbol *firstPartSymbol = objectLookup ? [FJSSymbol symbolForSelectorFirstPart:propertyName inObject:objectLookup] : nil;
    
    if ([valueFromJSObject isInstance]) {
        @try {
            id object = [[valueFromJSObject instance] valueForKey:propertyName];
            
            if (firstPartSymbol && !FJSKeyWasFound([valueFromJSObject instance], propertyName, object)) {
                return [self newJSValueForWrapper:[FJSValue valueWithSymbol:firstPartSymbol inRuntime:self]];
            }
            
            FJSValue *value = [FJSValue valueWithInstance:(__bridge CFTypeRef _Nonnull)(object) inRuntime:self];
            
            return [value JSValueRef];
            
        } @catch (NSException *exception) {
            ;
        }
    }
    
    if (firstPartSymbol) {
        return [self newJSValueForWrapper:[FJSValue valueWithSymbol:firstPartSymbol inRuntime:self]];
    }
    
    // Hey gus, if we want to be able to extend nsobjects, we need to do this:
    /*
    if ([propertyName isEqualToString:@"prototype"] && [valueFromJSObject isClass]) {
        
        JSStringRef jsName = JSStringCreateWithUTF8CString("Object");
        JSValueRef jsValue = JSObjectGetProperty([self contextRef], JSContextGetGlobalObject([self contextRef]), jsName, exception);
        JSStringRelease(jsName);
        
        jsName = JSStringCreateWithUTF8CString("prototype");
        JSValueRef jsPrototypeValue = JSObjectGetProperty([self contextRef], JSValueToObject([self contextRef], jsValue, nil), jsName, exception);
        JSStringRelease(jsName);
        
        return jsPrototypeValue;
    }
    */
    
    id object = [valueFromJSObject isInstance] ? [valueFromJSObject toObject] : nil;
    if ([object isKindOfClass:[NSString class]] || [object isKindOfClass:[NSArray class]]) {
        // special case bridging of NSString & NSArray w/ JS functions
        
        JSValueRef jsPropertyValue = FJSPrototypeForOBJCInstance([self contextRef], object, propertyName);
        if (jsPropertyValue) {
            return jsPropertyValue;
        }
        
        if ([object isKindOfClass:[NSArray class]]) {
            // special case this property.
            if ([propertyName isEqualToString:@"length"]) {
                return JSValueMakeNumber([self contextRef], [object count]);
            }
        }
    }
    
    
    return nil;
}


- (BOOL)setValue:(FJSValue*)arg forProperty:(NSString*)propertyName inObject:(FJSValue*)valueFromJSObject exception:(JSValueRef*)exception {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    if ([valueFromJSObject isStruct]) {
        BOOL worked = [valueFromJSObject setValue:arg onStructFieldNamed:propertyName];
        return worked;
    }
    
    if ([valueFromJSObject isInstance]) {
        // If we got here, it's probobably in the format foo.bar = 123; So let's rewrite it to setBar:?
        
        id array = [[valueFromJSObject instance] isKindOfClass:[NSArray class]] ? [valueFromJSObject instance] : nil;
        
        if (array && [propertyName isEqualToString:@"length"]) {
            // push(), pop(), splice(), and friends all do this when they're done.
            long long length = [arg toLongLong];
            long long count = [array count];
            
            if (length >= 0 && length < count && [array isKindOfClass:[NSMutableArray class]]) {
                [array removeObjectsInRange:NSMakeRange(length, count - length)];
            }
            else if (length != count) {
                FJSSetJSException([self contextRef], exception, [NSString stringWithFormat:@"Can't change the length of the array from %lld to %lld", count, length]);
            }
            return YES;
        }
        
        if (array && FJSStringIsNumber(propertyName) && ![array isKindOfClass:[NSMutableArray class]]) {
            // setValue:forKey: would try and set this on everything in the array.
            FJSSetJSException([self contextRef], exception, @"Can't change an NSArray. Try using an NSMutableArray.");
            return YES;
        }
        
        @try {
            
            if ([[valueFromJSObject instance] respondsToSelector:@selector(setFJSValue:forKeyedSubscript:inRuntime:)]) {
                if ([[valueFromJSObject instance] setFJSValue:arg forKeyedSubscript:propertyName inRuntime:self]) {
                    return YES;
                }
            }
            
            if ([[valueFromJSObject instance] respondsToSelector:@selector(setObject:forKeyedSubscript:)]) {
                [[valueFromJSObject instance] setObject:[arg toObjectForStorage] forKeyedSubscript:propertyName];
                return YES;
            }
            
            if (FJSStringIsNumber(propertyName) && [[valueFromJSObject instance] respondsToSelector:@selector(setObject:atIndexedSubscript:)]) {
                [[valueFromJSObject instance] setObject:[arg toObjectForStorage] atIndexedSubscript:[propertyName integerValue]];
                return YES;
            }
        }
        @catch (NSException * e) {
            [self reportNSException:e];
            return NO;
        }
        
        if (![propertyName length]) { // foo[''] = 1;
            return NO;
        }
        
        NSString *setName = [[propertyName substringToIndex:1] uppercaseString];
        setName = [setName stringByAppendingString:[propertyName substringFromIndex:1]];
        setName = [NSString stringWithFormat:@"set%@:", setName];
        
        if ([[valueFromJSObject instance] respondsToSelector:NSSelectorFromString(setName)]) {
            
            FJSSymbol *setterMethod = [FJSSymbol symbolForName:setName inObject:[valueFromJSObject instance]];
            FJSValue *setterValue = [FJSValue valueWithSymbol:setterMethod inRuntime:self];
            
            FJSFFI *ffi = [FJSFFI ffiWithFunction:setterValue caller:valueFromJSObject arguments:@[arg] runtime:self];
            
            [ffi callFunction];
            
            return YES;
        }
        
        NSError *outErr;
        id obj = [arg toObjectForStorage];
        if ([[valueFromJSObject instance] validateValue:&obj forKey:propertyName error:&outErr]) {
            @try {
                [[valueFromJSObject instance] setValue:obj forKey:propertyName];
            }
            @catch (NSException *e) {
                
                *exception = FJSNativeObjectToJSValue(e, [self contextRef]);
                
                //[self reportNSException:e];
                return NO;
            }
            return YES;
        }
        
    }
    
    return NO;
}


- (JSValueRef)invokeFunction:(FJSValue*)function onObject:(FJSValue*)object withArguments:(NSArray*)args exception:(JSValueRef *)exception {
    
    // There might be another runtime which is current, if something it called looked up a property of ours and that property has a getter.
    BOOL needsToPushRuntime = [FJSRuntime currentRuntime] != self;
    if (needsToPushRuntime) {
        [self pushAsCurrentFJS];
    }
    
    
    if (FJSTraceFunctionCalls) {
        NSLog(@"FJS_callAsFunction: '%@'", [[function symbol] name]);
    }
    
    
    FJSFFI *ffi = [FJSFFI ffiWithFunction:function caller:object arguments:args runtime:self];
    
    FJSValue *ret = [ffi callFunction];
    
    FMAssert(ret);
    FMAssert([ret isKindOfClass:[FJSValue class]]);
    
    if ([ret isInstance] && [[ret instance] isKindOfClass:[FJSValue class]]) {
        ret = [ret instance];
    }
    
    if ([ret runtime] != self) {
        ret = [ret valueForUseInRuntime:self];
    }
    
    JSValueRef returnRef = [ret JSValueRef];
    
    FMAssert(returnRef);
    
    if (needsToPushRuntime) {
        [self popAsCurrentFJS];
    }
    
    return returnRef;
}



/*
 
 Support for giving the first argument on its own, and the rest of the selector in an object after it:
 dictionary.setObject('v', {forKey: 'k'})
 NSColor.colorWithRed(1, {green: 0, blue: 0, alpha: 1})
 
 A method which takes the arguments as they are always wins. So if there's a foo:bar:, then foo_bar(1, {a: 2}) passes along the object.
 
 Keys can't repeat, so selectors like foo:bar:bar: need to be called another way.
 
 ECMAScript says the keys will stay in order if they are strings:
 <https://tc39.es/ecma262/#sec-ordinaryownpropertykeys>
 
 10.1.11.1 OrdinaryOwnPropertyKeys ( obj )
 The abstract operation OrdinaryOwnPropertyKeys takes argument obj (an Object) and returns a List of property keys. It performs the following steps when called:
 
 1. Let keys be a new empty List.
 2. For each own property key propertyKey of obj such that propertyKey is an array index, in ascending numeric index order, do
    a. Append propertyKey to keys.
 3. For each own property key propertyKey of obj such that propertyKey is a String and propertyKey is not an array index, in ascending chronological order of property creation, do
    a. Append propertyKey to keys.
 4. For each own property key propertyKey of obj such that propertyKey is a Symbol, in ascending chronological order of property creation, do
    a. Append propertyKey to keys.
 5. Return keys.
 
 */
- (BOOL)function:(FJSValue*)function onObject:(FJSValue*)object takesLabeledArguments:(NSArray*)args {
    
    FJSSymbol *symbol = [function symbol];
    
    if ([symbol isSelectorFirstPart]) {
        return YES; // It can't be called any other way.
    }
    
    // Methods that selectorFirstPart is good for take one argument at most, so two of them would be an error otherwise.
    if ([args count] != 2 || ![symbol selectorFirstPart] || !FJSIsPlainJSObject([args lastObject])) {
        return NO;
    }
    
    id target = [object isInstance] || [object isClass] ? [object instance] : nil;
    
    // The number of arguments isn't checked for methods without any, so whoever implements this could be expecting them.
    return target && ([[symbol arguments] count] || ![target respondsToSelector:@selector(doFJSFunction:inRuntime:withValues:returning:)]);
}

- (JSValueRef)invokeLabeledFunction:(FJSValue*)function onObject:(FJSValue*)object withArguments:(NSArray*)args exception:(JSValueRef *)exception {
    
    JSContextRef ctx    = [self contextRef];
    FJSSymbol *symbol   = [function symbol];
    NSString *firstPart = [symbol selectorFirstPart];
    
    if (!([object isInstance] || [object isClass]) || ![object instance]) {
        // var f = d.setObject; f('v', {forKey: 'k'});
        FJSSetJSException(ctx, exception, [NSString stringWithFormat:@"%@() needs to be called on an Objective-C object or class.", firstPart]);
        return JSValueMakeUndefined(ctx);
    }
    
    if ([args count] != 2 || !FJSIsPlainJSObject([args lastObject])) {
        FJSSetJSException(ctx, exception, [NSString stringWithFormat:@"%@ does not have a method named %@ which can be called this way. The rest of the selector goes in an object after the first argument: foo.setObject('v', {forKey: 'k'})", NSStringFromClass([[object instance] class]), firstPart]);
        return JSValueMakeUndefined(ctx);
    }
    
    return [self invokeMethodOnObject:object firstPart:firstPart firstArgument:[args firstObject] labeledArguments:[args lastObject] otherwiseFunction:[symbol isSelectorFirstPart] ? nil : function exception:exception];
}

// The selector is firstPart followed by the keys in labeledArguments. If there isn't a method for it then function is called with the arguments as they are, or it's an exception if there's no function.
- (JSValueRef)invokeMethodOnObject:(FJSValue*)object firstPart:(NSString*)firstPart firstArgument:(FJSValue*)firstArgument labeledArguments:(FJSValue*)labeledArguments otherwiseFunction:(nullable FJSValue*)function exception:(JSValueRef *)exception {
    
    JSContextRef ctx              = [self contextRef];
    id target                     = [object instance];
    JSObjectRef descriptionObject = JSValueToObject(ctx, [labeledArguments JSValueRef], NULL);
    JSValueRef jsException        = NULL;
    NSArray *argumentNames        = FJSOwnPropertyNames(ctx, descriptionObject, &jsException);
    
    if (jsException) {
        if (exception) {
            *exception = jsException;
        }
        return JSValueMakeUndefined(ctx);
    }
    
    NSString *reason            = [argumentNames count] ? nil : [NSString stringWithFormat:@"%@() could not find any selector parts in its argument.", firstPart];
    NSMutableString *methodName = [NSMutableString stringWithFormat:@"%@:", firstPart];
    
    for (NSString *argumentName in argumentNames) {
        
        if ([argumentName rangeOfString:@":"].location != NSNotFound) {
            reason = [NSString stringWithFormat:@"%@() adds the colons to the selector, so '%@' can't have any.", firstPart, argumentName];
            break;
        }
        
        [methodName appendFormat:@"%@:", argumentName];
    }
    
    FJSSymbol *symbol = reason ? nil : [FJSSymbol symbolForSelectorName:methodName inObject:target];
    
    if (!symbol && function) {
        return [self invokeFunction:function onObject:object withArguments:@[firstArgument, labeledArguments] exception:exception];
    }
    
    if (!symbol) {
        FJSSetJSException(ctx, exception, reason ? reason : [NSString stringWithFormat:@"%@ does not have a method named %@.", NSStringFromClass([target class]), methodName]);
        return JSValueMakeUndefined(ctx);
    }
    
    // A getter can hand us something that nobody else is holding on to, and the garbage collector can't see into an NSArray (or malloced memory).
    NSMutableArray *methodArguments = [NSMutableArray arrayWithCapacity:[argumentNames count] + 1];
    JSValueRef *protectedValues     = calloc([argumentNames count], sizeof(JSValueRef));
    size_t protectedCount           = 0;
    
    [methodArguments addObject:firstArgument]; // JavaScriptCore is holding on to this one.
    
    @try {
        
        for (NSString *argumentName in argumentNames) {
            
            JSStringRef jsName       = JSStringCreateWithCFString((__bridge CFStringRef)argumentName);
            JSValueRef argumentValue = JSObjectGetProperty(ctx, descriptionObject, jsName, &jsException);
            JSStringRelease(jsName);
            
            if (jsException) {
                if (exception) {
                    *exception = jsException;
                }
                return JSValueMakeUndefined(ctx);
            }
            
            JSValueProtect(ctx, argumentValue);
            protectedValues[protectedCount++] = argumentValue;
            
            [methodArguments addObject:[FJSValue valueWithJSValueRef:argumentValue inRuntime:self]];
        }
        
        FJSValue *method = [FJSValue valueWithSymbol:symbol inRuntime:self];
        
        return [self invokeFunction:method onObject:object withArguments:methodArguments exception:exception];
    }
    @finally {
        for (size_t idx = 0; idx < protectedCount; idx++) {
            JSValueUnprotect(ctx, protectedValues[idx]);
        }
        free(protectedValues);
    }
}

- (JSValueRef)convertObject:(FJSValue*)valueObject toType:(JSType)type exception:(JSValueRef*)exception {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    if ([valueObject isInstance] || [valueObject isBlock] || [valueObject isClass] || [[[valueObject symbol] runtimeType] hasPrefix:@"^{C"]) {
        
        id o = [valueObject instance];
        
        if (!o) {
            return JSValueMakeNull([self contextRef]);
        }
        
        if (type == kJSTypeNumber) {
            
            if ([o isKindOfClass:[NSNumber class]] || (([o isKindOfClass:[NSString class]] && FJSStringIsNumber(o)))) {
                return JSValueMakeNumber([self contextRef], [o doubleValue]);
            }
        }
        
        // Fuck it, you're getting a string.
        JSStringRef string = JSStringCreateWithCFString((__bridge CFStringRef)FJSDescriptionOfObject(o));
        JSValueRef value = JSValueMakeString([self contextRef], string);
        JSStringRelease(string);
        return value;
    }
    
    if ([valueObject isStruct]) {
        
        NSString *s = [valueObject structToString];
        
        if (s) {
            JSStringRef string = JSStringCreateWithCFString((__bridge CFStringRef)s);
            JSValueRef value = JSValueMakeString([self contextRef], string);
            JSStringRelease(string);
            return value;
        }
        
        return JSValueMakeBoolean([self contextRef], false);
    }
    
    if ([valueObject isClassMethod] || [valueObject isInstanceMethod] || [valueObject isCFunction]) {
        
        if ([[valueObject symbol] name]) {
            JSStringRef string = JSStringCreateWithCFString((__bridge CFStringRef)[[valueObject symbol] name]);
            JSValueRef value = JSValueMakeString([self contextRef], string);
            JSStringRelease(string);
            return value;
        }
        
        return JSValueMakeBoolean([self contextRef], false);
    }
    
    
    return JSValueMakeNumber([self contextRef], [valueObject toDouble]);
}


@end

static void FJS_initialize(JSContextRef ctx, JSObjectRef object) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    FJSRuntime *runtime = [FJSRuntime runtimeInContext:ctx];
    [runtime initializeJSObjectRef:object];
    
}

static bool FJS_hasProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyNameJS) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    NSString *propertyName = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, propertyNameJS));
    
    FJSTrace(@"propertyName: %@", propertyName);
    
    if ([propertyName isEqualToString:FJSRuntimeLookupKey] || [propertyName isEqualToString:@"Object"]) {
        return NO;
    }
    
    FJSRuntime *runtime = [FJSRuntime runtimeInContext:ctx];
    
    FJSValue *fobj = [FJSValue valueWithJSValueRef:object inRuntime:runtime];
    
    @try {
        return [runtime object:fobj hasProperty:propertyName];
    }
    @catch (NSException *e) {
        debug(@"Exception looking for %@: %@", propertyName, e);
        return NO;
    }
}


JSValueRef FJS_getProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyNameJS, JSValueRef *exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    NSString *propertyName = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, propertyNameJS));
    if ([propertyName isEqualToString:FJSRuntimeLookupKey] || [propertyName isEqualToString:@"Object"]) {
        return nil;
    }
    
    FJSRuntime *runtime = [FJSRuntime runtimeInContext:ctx];
    FJSValue *valueFromJSObject = [FJSValue valueWithJSValueRef:object inRuntime:runtime];
    
    @try {
        return [runtime getProperty:propertyName inObject:valueFromJSObject exception:exception];
    }
    @catch (NSException *e) {
        FJSSetJSExceptionFromNSException(ctx, exception, e);
        return JSValueMakeUndefined(ctx);
    }
}

static bool FJS_deleteProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyName, JSValueRef* exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    FJSValue *value = (__bridge FJSValue *)JSObjectGetPrivate(object);
    if ([value isKindOfClass:[FJSValue class]] && [value isInstance] && [[value instance] isKindOfClass:[NSMutableDictionary class]]) {
        
        NSString *name = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, propertyName));
        
        @try {
            if ([[value instance] objectForKey:name]) {
                [[value instance] removeObjectForKey:name];
                return YES;
            }
        }
        @catch (NSException *e) {
            FJSSetJSExceptionFromNSException(ctx, exception, e);
            return YES;
        }
    }
    
    return NO;
}

static void FJS_getPropertyNames(JSContextRef ctx, JSObjectRef object, JSPropertyNameAccumulatorRef propertyNames) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
}


static bool FJS_setProperty(JSContextRef ctx, JSObjectRef object, JSStringRef propertyNameJS, JSValueRef value, JSValueRef* exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    NSString *propertyName = (NSString *)CFBridgingRelease(JSStringCopyCFString(kCFAllocatorDefault, propertyNameJS));
    if ([propertyName isEqualToString:FJSRuntimeLookupKey]) {
        return NO;
    }
    
    if (!JSObjectGetPrivate(object)) { // We didn't make this object.
        return NO;
    }
    
    FJSRuntime *runtime  = [FJSRuntime runtimeInContext:ctx];
    FJSValue *fvalue     = [FJSValue valueWithJSValueRef:value inRuntime:runtime];
    FJSValue *fobject    = [FJSValue valueWithJSValueRef:object inRuntime:runtime];
    
    @try {
        return [runtime setValue:fvalue forProperty:propertyName inObject:fobject exception:exception];
    }
    @catch (NSException *e) {
        FJSSetJSExceptionFromNSException(ctx, exception, e);
        return NO;
    }
}

static JSObjectRef FJS_callAsConstructor(JSContextRef ctx, JSObjectRef constructor, size_t argumentCount, const JSValueRef arguments[], JSValueRef* exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    // JSC wants an object or an exception from us, and crashes when it doesn't get either.
    FJSValue *value = (__bridge FJSValue *)JSObjectGetPrivate(constructor);
    
    if ([value isClass]) {
        NSString *className = NSStringFromClass([value rtClass]);
        FJSSetJSException(ctx, exception, [NSString stringWithFormat:@"%@ can't be used with the new operator. Try %@.new() or %@.alloc().init()", className, className, className]);
    }
    else {
        FJSSetJSException(ctx, exception, @"This object can't be used with the new operator");
    }
    
    return nil;
}

static bool FJS_hasInstance(JSContextRef ctx, JSObjectRef constructor, JSValueRef possibleInstance, JSValueRef* exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    // `x instanceof NSFoo` - only meaningful when the left side wraps an ObjC instance and the right side wraps a class.
    FJSValue *constructorValue = (__bridge FJSValue *)JSObjectGetPrivate(constructor);
    if (![constructorValue isKindOfClass:[FJSValue class]] || ![constructorValue isClass]) {
        return NO;
    }
    
    if (!JSValueIsObject(ctx, possibleInstance)) {
        return NO;
    }
    
    JSObjectRef possibleInstanceObject = JSValueToObject(ctx, possibleInstance, NULL);
    FJSValue *instanceValue = possibleInstanceObject ? (__bridge FJSValue *)JSObjectGetPrivate(possibleInstanceObject) : nil;
    if (![instanceValue isKindOfClass:[FJSValue class]] || ![instanceValue isInstance]) {
        return NO;
    }
    
    return [[instanceValue instance] isKindOfClass:[constructorValue rtClass]];
}


static JSValueRef FJS_callAsFunction(JSContextRef context, JSObjectRef functionJS, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    FJSRuntime *runtime = [FJSRuntime runtimeInContext:context];
    
    
    FJSValue *objectToCall   = [FJSValue valueWithJSValueRef:thisObject inRuntime:runtime];
    FJSValue *functionToCall = [FJSValue valueWithJSValueRef:functionJS inRuntime:runtime];
    if ([functionToCall isInstance]) {
        debug(@"Why is an instance being called as a function?");
        return [functionToCall nativeJSValueRef];
        
    }
    
    // FIXME: Is there anyway to tell the array that the FJSValues are read only?
    NSMutableArray *args = [NSMutableArray arrayWithCapacity:argumentCount];
    for (size_t idx = 0; idx < argumentCount; idx++) {
        JSValueRef jsArg = arguments[idx];
        FJSValue *arg = [FJSValue valueWithJSValueRef:jsArg inRuntime:runtime];
        assert(arg);
        [args addObject:arg];
    }
    
    if ([runtime function:functionToCall onObject:objectToCall takesLabeledArguments:args]) {
        return [runtime invokeLabeledFunction:functionToCall onObject:objectToCall withArguments:args exception:exception];
    }
    
    if (!([functionToCall isCFunction] || [functionToCall isClassMethod] || [functionToCall isInstanceMethod] || [functionToCall isBlock])) {
        // JSC thinks everything we wrap is a function, so things like NSString() get here.
        NSString *name = [functionToCall isClass] ? NSStringFromClass([functionToCall rtClass]) : @"This object";
        FJSSetJSException(context, exception, [NSString stringWithFormat:@"%@ is not a function", name]);
        return JSValueMakeUndefined(context);
    }
    
    return [runtime invokeFunction:functionToCall onObject:objectToCall withArguments:args exception:exception];
}

// This function is only invoked when converting an object to number or string
static JSValueRef FJS_convertToType(JSContextRef context, JSObjectRef object, JSType type, JSValueRef* exception) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    FJSRuntime *runtime       = [FJSRuntime runtimeInContext:context];
    FJSValue *objectToConvert = [FJSValue valueWithJSValueRef:object inRuntime:runtime];
    
    @try {
        return [runtime convertObject:objectToConvert toType:type exception:exception];
    }
    @catch (NSException *e) {
        FJSSetJSExceptionFromNSException(context, exception, e);
        return JSValueMakeUndefined(context);
    }
}

static void FJS_finalize(JSObjectRef object) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    CFTypeRef value = JSObjectGetPrivate(object);
    
    if (value) {
        
        if ([(__bridge id)value isKindOfClass:[FJSValue class]]) {
            FMAssert(![(__bridge FJSValue*)value isJSNative]); // Sanity.
            
            [(__bridge FJSValue*)value setDebugFinalizeCalled:YES];
            
            // Someone in Objective-C might still be holding on to the FJSValue. If it goes back to JavaScript, it needs a new wrapper.
            if ([(__bridge FJSValue*)value jsValRef] == object) {
                [(__bridge FJSValue*)value setJsValRef:nil];
            }
            
            FJSRuntime *rt = [(__bridge FJSValue*)value runtime];
            
            if ([rt finalizeHandler]) {
                [rt finalizeHandler](rt, (__bridge FJSValue*)value);
            }
        }
        else {
            FMAssert([(__bridge id)value isKindOfClass:[FJSValue class]]); // When isn't this the case?
        }
        
        CFRelease(value);
    }
}


static JSValueRef FJSPrototypeForOBJCInstance(JSContextRef ctx, id instance, NSString *name) {
    FJSTrace(@"%s:%d", __FUNCTION__, __LINE__);
    
    char *propName = nil;
    if ([instance isKindOfClass:[NSString class]]) {
        propName = "String";
    }
    else if ([instance isKindOfClass:[NSArray class]]) {
        propName = "Array";
    }
    
    if (!propName) {
        return nil;
    }
    
    JSValueRef exception = nil;
    JSStringRef jsPropertyName = JSStringCreateWithUTF8CString(propName);
    JSValueRef jsPropertyValue = JSObjectGetProperty(ctx, JSContextGetGlobalObject(ctx), jsPropertyName, &exception);
    JSStringRelease(jsPropertyName);
    
    jsPropertyName = JSStringCreateWithUTF8CString("prototype");
    jsPropertyValue = JSObjectGetProperty(ctx, JSValueToObject(ctx, jsPropertyValue, nil), jsPropertyName, &exception);
    JSStringRelease(jsPropertyName);
    
    jsPropertyName = JSStringCreateWithUTF8CString([name UTF8String]);
    jsPropertyValue = JSObjectGetProperty(ctx, JSValueToObject(ctx, jsPropertyValue, nil), jsPropertyName, &exception);
    JSStringRelease(jsPropertyName);
    
    if (jsPropertyValue && JSValueGetType(ctx, jsPropertyValue) == kJSTypeObject) {
        // OK, there's a JS String method with the same name as propertyName.  Let's use that.
        return jsPropertyValue;
    }
    
    return nil;
}

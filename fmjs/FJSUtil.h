//
//  FJSUtil.h
//  yd
//
//  Created by August Mueller on 9/13/18.
//  Copyright © 2018 Flying Meat Inc. All rights reserved.
//

#import <Foundation/Foundation.h>
@import JavaScriptCore;

// kJSTypeSymbol and kJSTypeBigInt aren't in all of the SDKs we build with, but scripts can still make them.
#define FJSTypeSymbol ((JSType)6)
#define FJSTypeBigInt ((JSType)7)

BOOL FJSCharEquals(const char *__s1, const char *__s2);
BOOL FJSIsNaN(double d);
double FJSNaN(void);
NSString *FJSDescriptionOfObject(id object);
BOOL FJSTypeIsCharPointerOrArray(NSString *runtimeType);
size_t FJSSizeOfType(NSString *runtimeType);
BOOL FJSStringIsNumber(NSString *s);

NSString *FJSStructNameFromRuntimeType(NSString *runtimeType);

id FJSNativeObjectFromJSValue(JSValueRef jsValue, NSString *typeEncoding, JSContextRef context);
JSValueRef FJSNativeObjectToJSValue(id o, JSContextRef context);
JSValueRef FJSNativeObjectToJSValueOfType(id o, JSContextRef context, JSType type);

JSPropertyNameArrayRef FJSCopyPropertyNames(JSContextRef context, JSObjectRef object, JSValueRef *exception);

NSString *FJSNameForJSType(JSType type);

BOOL FJSGetAlignmentOfTypeEncoding(size_t * alignmentPtr, char encoding);
BOOL FJSTypeEncodingIsNumeric(char encoding);
BOOL FJSInstanceIsBlock(id possibleBlock);
void *FJSCallAddressForBlock(id block);
const char *FJSTypeEncodingForBlock(id theBlock);

BOOL FJSGetSizeOfTypeEncoding(size_t *sizePtr, char encoding);

NSString *FJSUUID(void);

NSString *FJSResolveModuleAtPath(NSString *module, NSString *path);

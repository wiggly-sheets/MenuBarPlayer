// Copyright (c) 2025 Jonas van den Berg
// This file is licensed under the BSD 3-Clause License.

#include "private/MediaRemote.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include "MediaRemoteAdapter.h"
#include "adapter/globals.h"
#include "utility/helpers.h"

static id callObjectGetter(id target, SEL selector) {
    if (!target || !selector || ![target respondsToSelector:selector]) {
        return nil;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id result = [target performSelector:selector];
#pragma clang diagnostic pop
    return result;
}

static void callBoolSetter(id target, SEL selector, BOOL value) {
    if (!target || !selector || ![target respondsToSelector:selector]) {
        return;
    }
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if (!signature) {
        return;
    }
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setSelector:selector];
    [invocation setArgument:&value atIndex:2];
    [invocation invokeWithTarget:target];
}

typedef struct {
    NSUInteger location;
    NSUInteger length;
} MRAQueueRange;

static id callRangeFactory(Class cls, SEL selector) {
    if (!cls || ![cls respondsToSelector:selector]) {
        return nil;
    }
    NSMethodSignature *signature = [cls methodSignatureForSelector:selector];
    if (!signature) {
        return nil;
    }
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setSelector:selector];
    MRAQueueRange range = {0, 25};
    [invocation setArgument:&range atIndex:2];
    [invocation invokeWithTarget:cls];
    id result = nil;
    [invocation getReturnValue:&result];
    return result;
}

static NSString *stringOrNil(id value) {
    if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
        return (NSString *)value;
    }
    return nil;
}

void adapter_queue() {
    @try {
        Class requestClass = objc_getClass("MRPlaybackQueueRequest");
        id request = callRangeFactory(requestClass, @selector(defaultPlaybackQueueRequestWithRange:));
        if (!request) {
            printOut(@"null");
            return;
        }
        callBoolSetter(request, @selector(setIncludeMetadata:), YES);
        callBoolSetter(request, @selector(setIncludeInfo:), YES);
        if (!g_mediaRemote.requestNowPlayingPlaybackQueueSync) {
            printOut(@"null");
            return;
        }
        id queue = g_mediaRemote.requestNowPlayingPlaybackQueueSync(request);
        id items = callObjectGetter(queue, @selector(contentItems));
        if (![items isKindOfClass:[NSArray class]]) {
            printOut(@"null");
            return;
        }
        NSMutableArray *out = [NSMutableArray array];
        for (id item in (NSArray *)items) {
            NSString *title = stringOrNil(callObjectGetter(item, @selector(title)));
            if (!title) {
                continue;
            }
            NSMutableDictionary *dict = [NSMutableDictionary dictionary];
            NSString *identifier = stringOrNil(callObjectGetter(item, @selector(identifier)));
            if (identifier) {
                dict[@"identifier"] = identifier;
            }
            dict[@"title"] = title;
            NSString *artist = stringOrNil(callObjectGetter(item, @selector(trackArtistName)));
            if (artist) {
                dict[@"artist"] = artist;
            }
            NSString *album = stringOrNil(callObjectGetter(item, @selector(albumName)));
            if (album) {
                dict[@"album"] = album;
            }
            [out addObject:dict];
        }
        printOut(serializeJsonDictionarySafe(@{@"queueItems": out}, false));
    } @catch (NSException *exception) {
        (void)exception;
        printOut(@"null");
    }
}

void adapter_queue_env() {
    adapter_queue();
}

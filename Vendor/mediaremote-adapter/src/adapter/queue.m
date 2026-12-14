// @license BSD-3-Clause
// Now Playing playback queue reader (read-only).
// Based on the playback-queue request pattern shipped by the Isleta project.

#include "private/MediaRemote.h"

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

#import "MediaRemoteAdapter.h"
#import "adapter/globals.h"
#import "utility/helpers.h"

#define QUEUE_TIMEOUT_MILLIS 3000
#define JSON_NULL @"null"
#define QUEUE_MAX_LENGTH 100

@interface MRPlaybackQueueRequest : NSObject
+ (id)defaultPlaybackQueueRequestWithRange:(NSRange)range;
- (void)setIncludeMetadata:(BOOL)include;
- (void)setIncludeInfo:(BOOL)include;
@end

@interface MRPlaybackQueue : NSObject
- (NSArray *)contentItems;
@end

@interface MRContentItemMetadata : NSObject
- (NSString *)title;
- (NSString *)trackArtistName;
- (NSString *)albumName;
@end

@interface MRContentItem : NSObject
- (id)metadata;
- (NSString *)identifier;
@end

static NSDictionary *queueItemDictionary(id item, NSInteger index) {
    if (![item respondsToSelector:@selector(metadata)]) {
        return nil;
    }
    MRContentItemMetadata *metadata = (MRContentItemMetadata *)[item metadata];
    if (!metadata || ![metadata respondsToSelector:@selector(title)]) {
        return nil;
    }
    id titleValue = [metadata title];
    if (![titleValue isKindOfClass:[NSString class]] || [titleValue length] == 0) {
        return nil;
    }
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"title"] = titleValue;
    // Native queue offset: preserved even when title-less items before
    // this one are dropped, so the offset stays valid for queue jumps.
    dict[@"index"] = @(index);
    if ([metadata respondsToSelector:@selector(trackArtistName)]) {
        id artist = [metadata trackArtistName];
        if ([artist isKindOfClass:[NSString class]] && [artist length] > 0) {
            dict[@"artist"] = artist;
        }
    }
    if ([metadata respondsToSelector:@selector(albumName)]) {
        id album = [metadata albumName];
        if ([album isKindOfClass:[NSString class]] && [album length] > 0) {
            dict[@"album"] = album;
        }
    }
    if ([item respondsToSelector:@selector(identifier)]) {
        id identifier = [(MRContentItem *)item identifier];
        if ([identifier isKindOfClass:[NSString class]] && [identifier length] > 0) {
            dict[@"identifier"] = identifier;
        }
    }
    return [dict copy];
}

void adapter_queue() {
    Class requestClass = NSClassFromString(@"MRPlaybackQueueRequest");
    if (!g_mediaRemote.requestNowPlayingPlaybackQueueSync || !requestClass
        || ![requestClass respondsToSelector:@selector(defaultPlaybackQueueRequestWithRange:)]) {
        printOut(JSON_NULL);
        return;
    }
    id request = [requestClass defaultPlaybackQueueRequestWithRange:NSMakeRange(0, QUEUE_MAX_LENGTH)];
    if (!request) {
        printOut(JSON_NULL);
        return;
    }
    if ([request respondsToSelector:@selector(setIncludeMetadata:)]) {
        [(MRPlaybackQueueRequest *)request setIncludeMetadata:YES];
    }
    if ([request respondsToSelector:@selector(setIncludeInfo:)]) {
        [(MRPlaybackQueueRequest *)request setIncludeInfo:YES];
    }
    __block NSArray *result = nil;
    __block BOOL finished = NO;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    g_mediaRemote.requestNowPlayingPlaybackQueueSync(request, g_serialdispatchQueue, ^(id queue, NSError *error) {
        if (!error && queue && [queue respondsToSelector:@selector(contentItems)]) {
            NSArray *items = [(MRPlaybackQueue *)queue contentItems];
            NSMutableArray *out = [NSMutableArray array];
            for (NSUInteger itemIndex = 0; itemIndex < [items count]; itemIndex++) {
                NSDictionary *itemDict = queueItemDictionary([items objectAtIndex:itemIndex], (NSInteger)itemIndex);
                if (itemDict) {
                    [out addObject:itemDict];
                }
            }
            result = [out copy];
        }
        finished = YES;
        dispatch_group_leave(group);
    });
    long waitResult = dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, QUEUE_TIMEOUT_MILLIS * NSEC_PER_MSEC));
    if (waitResult != 0 || !finished || !result) {
        printOut(JSON_NULL);
        return;
    }
    printOut(serializeJsonDictionarySafe(@{@"queueItems": result}, false));
}

void adapter_queue_env() {
    adapter_queue();
}

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BoltTorrentFileInfo : NSObject
@property (nonatomic, assign) NSInteger index;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, assign) int64_t size;
@property (nonatomic, assign) int64_t downloaded;
@property (nonatomic, assign) NSInteger priority;
@end

@interface BoltTorrentPreview : NSObject
@property (nonatomic, copy) NSString *infoHash;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) int64_t totalBytes;
@property (nonatomic, copy) NSArray<BoltTorrentFileInfo *> *files;
@end

@interface BoltTorrentStatus : NSObject
@property (nonatomic, copy) NSString *infoHash;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) int64_t totalBytes;
@property (nonatomic, assign) int64_t downloadedBytes;
@property (nonatomic, assign) double downloadRate;
@property (nonatomic, assign) double uploadRate;
@property (nonatomic, assign) int64_t totalUploaded;
@property (nonatomic, assign) NSInteger peers;
@property (nonatomic, assign) NSInteger seeds;
@property (nonatomic, assign) BOOL paused;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) BOOL hasMetadata;
@property (nonatomic, copy) NSString *stateText;
@property (nonatomic, copy) NSArray<BoltTorrentFileInfo *> *files;
@end

@interface BoltTorrentBridge : NSObject

- (instancetype)initWithSaveDirectory:(NSString *)saveDir resumeDirectory:(NSString *)resumeDir;

- (nullable BoltTorrentPreview *)inspectTorrentFileAtPath:(NSString *)torrentPath
                                                errorText:(NSString * _Nullable * _Nullable)errorText;

- (nullable NSString *)addMagnetForMetadataPreview:(NSString *)magnetURI
                                       saveSubpath:(NSString *)subpath
                                         errorText:(NSString * _Nullable * _Nullable)errorText;

- (nullable NSString *)addMagnetURI:(NSString *)magnetURI
                        saveSubpath:(NSString *)subpath
                          errorText:(NSString * _Nullable * _Nullable)errorText;

- (nullable NSString *)addTorrentFileAtPath:(NSString *)torrentPath
                                saveSubpath:(NSString *)subpath
                            selectedIndices:(nullable NSArray<NSNumber *> *)selectedIndices
                                  errorText:(NSString * _Nullable * _Nullable)errorText;

- (BOOL)restoreWithResumeData:(NSData *)resumeData
                  saveSubpath:(NSString *)subpath
                    errorText:(NSString * _Nullable * _Nullable)errorText;

- (void)applySelectedFileIndices:(NSArray<NSNumber *> *)selectedIndices forHash:(NSString *)infoHash;
- (void)pauseTorrentWithHash:(NSString *)infoHash;
- (void)resumeTorrentWithHash:(NSString *)infoHash;
- (void)removeTorrentWithHash:(NSString *)infoHash deleteFiles:(BOOL)deleteFiles;
- (void)setFilePriority:(NSInteger)priority atIndex:(NSInteger)index forHash:(NSString *)infoHash;
- (void)requestSaveResumeDataForHash:(NSString *)infoHash;
- (void)setDisableSeedingPermanently:(BOOL)disabled;
- (void)pollAlertsWithResumeCallback:(void (^)(NSString *infoHash, NSData *resumeData))resumeCallback;
- (NSArray<BoltTorrentStatus *> *)allStatuses;
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END

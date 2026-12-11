#import "BoltTorrentBridge.h"

#include <libtorrent/session.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <vector>

@implementation BoltTorrentFileInfo
@end

@implementation BoltTorrentPreview
@end

@implementation BoltTorrentStatus
@end

namespace {
std::string hexFromBytes(const char *data, size_t len) {
    static const char hex[] = "0123456789abcdef";
    std::string out;
    out.reserve(len * 2);
    for (size_t i = 0; i < len; ++i) {
        unsigned char b = static_cast<unsigned char>(data[i]);
        out.push_back(hex[(b >> 4) & 0xF]);
        out.push_back(hex[b & 0xF]);
    }
    return out;
}

std::string hexFromInfoHashes(const lt::info_hash_t &ih) {
    if (ih.has_v1()) {
        return hexFromBytes(ih.v1.data(), ih.v1.size());
    }
    return hexFromBytes(ih.v2.data(), ih.v2.size());
}

NSString *stateStringForStatus(const lt::torrent_status &st, BOOL seedingDisabled) {
    if (st.is_finished || st.is_seeding) {
        return seedingDisabled ? @"Completed (Seeding Off)" : (st.state == lt::torrent_status::seeding ? @"Seeding" : @"Completed");
    }
    if ((st.flags & lt::torrent_flags::paused) && !(st.flags & lt::torrent_flags::auto_managed)) {
        return @"Paused";
    }
    switch (st.state) {
        case lt::torrent_status::checking_files: return @"Checking";
        case lt::torrent_status::downloading_metadata: return @"Fetching Metadata";
        case lt::torrent_status::downloading: return @"Downloading";
        case lt::torrent_status::finished: return @"Completed";
        case lt::torrent_status::seeding: return seedingDisabled ? @"Completed (Seeding Off)" : @"Seeding";
        case lt::torrent_status::checking_resume_data: return @"Fast-Resume Check";
        default: return @"Active";
    }
}
} // namespace

@interface BoltTorrentBridge () {
    std::unique_ptr<lt::session> _session;
    std::mutex _mutex;
    NSString *_baseSaveDir;
    NSString *_resumeDir;
    BOOL _seedingDisabled;
}
@end

@implementation BoltTorrentBridge

- (instancetype)initWithSaveDirectory:(NSString *)saveDir resumeDirectory:(NSString *)resumeDir {
    self = [super init];
    if (self) {
        _baseSaveDir = [saveDir copy];
        _resumeDir = [resumeDir copy];
        _seedingDisabled = YES;

        lt::settings_pack pack;
        pack.set_str(lt::settings_pack::user_agent, "BoltDownloader/1.0 libtorrent/2.0.11");
        pack.set_str(lt::settings_pack::dht_bootstrap_nodes,
                     "router.bittorrent.com:6881,dht.transmissionbt.com:6881,router.utorrent.com:6881");
        pack.set_bool(lt::settings_pack::enable_dht, true);
        pack.set_bool(lt::settings_pack::enable_lsd, true);
        pack.set_bool(lt::settings_pack::enable_upnp, true);
        pack.set_bool(lt::settings_pack::enable_natpmp, true);
        pack.set_bool(lt::settings_pack::enable_incoming_utp, true);
        pack.set_bool(lt::settings_pack::enable_outgoing_utp, true);
        pack.set_bool(lt::settings_pack::seeding_outgoing_connections, false);
        pack.set_int(lt::settings_pack::connections_limit, 160);
        pack.set_int(lt::settings_pack::active_downloads, 5);
        pack.set_int(lt::settings_pack::active_seeds, 0);
        pack.set_int(lt::settings_pack::share_ratio_limit, 0);
        pack.set_int(lt::settings_pack::seed_time_limit, 0);
        pack.set_int(lt::settings_pack::seed_time_ratio_limit, 0);
        pack.set_int(lt::settings_pack::alert_mask,
                     lt::alert_category::status |
                     lt::alert_category::storage |
                     lt::alert_category::error);

        _session = std::make_unique<lt::session>(pack);
    }
    return self;
}

- (nullable BoltTorrentPreview *)inspectTorrentFileAtPath:(NSString *)torrentPath
                                                errorText:(NSString * _Nullable * _Nullable)errorText {
    lt::error_code ec;
    auto ti = std::make_shared<lt::torrent_info>(torrentPath.UTF8String, ec);
    if (ec || !ti) {
        if (errorText) *errorText = ec ? [NSString stringWithUTF8String:ec.message().c_str()] : @"Invalid torrent file";
        return nil;
    }

    BoltTorrentPreview *preview = [[BoltTorrentPreview alloc] init];
    std::string hashStr = hexFromInfoHashes(ti->info_hashes());
    preview.infoHash = [NSString stringWithUTF8String:hashStr.c_str()];
    preview.name = ti->name().empty() ? preview.infoHash : [NSString stringWithUTF8String:ti->name().c_str()];
    preview.totalBytes = ti->total_size();

    NSMutableArray<BoltTorrentFileInfo *> *files = [NSMutableArray array];
    const lt::file_storage &fs = ti->files();
    int count = ti->num_files();
    for (int i = 0; i < count; ++i) {
        lt::file_index_t idx{i};
        BoltTorrentFileInfo *fi = [[BoltTorrentFileInfo alloc] init];
        fi.index = i;
        std::string rel = fs.file_path(idx);
        fi.path = [NSString stringWithUTF8String:rel.c_str()];
        fi.size = fs.file_size(idx);
        fi.downloaded = 0;
        fi.priority = 4;
        [files addObject:fi];
    }
    preview.files = files;
    return preview;
}

- (nullable NSString *)addMagnetForMetadataPreview:(NSString *)magnetURI
                                       saveSubpath:(NSString *)subpath
                                         errorText:(NSString * _Nullable * _Nullable)errorText {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return nil;

    lt::error_code ec;
    lt::add_torrent_params params = lt::parse_magnet_uri(magnetURI.UTF8String, ec);
    if (ec) {
        if (errorText) *errorText = [NSString stringWithUTF8String:ec.message().c_str()];
        return nil;
    }

    NSString *dest = [_baseSaveDir stringByAppendingPathComponent:subpath];
    [[NSFileManager defaultManager] createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil];
    params.save_path = dest.UTF8String;
    params.flags &= ~lt::torrent_flags::paused;
    params.flags |= lt::torrent_flags::auto_managed;
    params.flags |= lt::torrent_flags::default_dont_download;

    std::string hashStr = hexFromInfoHashes(params.info_hashes);
    _session->async_add_torrent(std::move(params));
    return [NSString stringWithUTF8String:hashStr.c_str()];
}

- (nullable NSString *)addMagnetURI:(NSString *)magnetURI
                        saveSubpath:(NSString *)subpath
                          errorText:(NSString * _Nullable * _Nullable)errorText {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return nil;

    lt::error_code ec;
    lt::add_torrent_params params = lt::parse_magnet_uri(magnetURI.UTF8String, ec);
    if (ec) {
        if (errorText) *errorText = [NSString stringWithUTF8String:ec.message().c_str()];
        return nil;
    }

    NSString *dest = [_baseSaveDir stringByAppendingPathComponent:subpath];
    [[NSFileManager defaultManager] createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil];
    params.save_path = dest.UTF8String;
    params.flags &= ~lt::torrent_flags::paused;
    params.flags |= lt::torrent_flags::auto_managed;

    std::string hashStr = hexFromInfoHashes(params.info_hashes);
    _session->async_add_torrent(std::move(params));
    return [NSString stringWithUTF8String:hashStr.c_str()];
}

- (nullable NSString *)addTorrentFileAtPath:(NSString *)torrentPath
                                saveSubpath:(NSString *)subpath
                            selectedIndices:(nullable NSArray<NSNumber *> *)selectedIndices
                                  errorText:(NSString * _Nullable * _Nullable)errorText {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return nil;

    lt::error_code ec;
    auto ti = std::make_shared<lt::torrent_info>(torrentPath.UTF8String, ec);
    if (ec || !ti) {
        if (errorText) *errorText = ec ? [NSString stringWithUTF8String:ec.message().c_str()] : @"Invalid torrent file";
        return nil;
    }

    lt::add_torrent_params params;
    params.ti = ti;
    NSString *dest = [_baseSaveDir stringByAppendingPathComponent:subpath];
    [[NSFileManager defaultManager] createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil];
    params.save_path = dest.UTF8String;
    params.flags &= ~lt::torrent_flags::paused;
    params.flags |= lt::torrent_flags::auto_managed;

    if (selectedIndices != nil) {
        std::set<int> selectedSet;
        for (NSNumber *num in selectedIndices) {
            selectedSet.insert(num.intValue);
        }
        int totalFiles = ti->num_files();
        params.file_priorities.resize(static_cast<size_t>(totalFiles), lt::dont_download);
        for (int i = 0; i < totalFiles; ++i) {
            if (selectedSet.count(i) > 0) {
                params.file_priorities[static_cast<size_t>(i)] = lt::default_priority;
            }
        }
    }

    std::string hashStr = hexFromInfoHashes(ti->info_hashes());
    _session->async_add_torrent(std::move(params));
    return [NSString stringWithUTF8String:hashStr.c_str()];
}

- (BOOL)restoreWithResumeData:(NSData *)resumeData
                  saveSubpath:(NSString *)subpath
                    errorText:(NSString * _Nullable * _Nullable)errorText {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session || resumeData.length == 0) return NO;

    lt::error_code ec;
    lt::span<const char> span(static_cast<const char *>(resumeData.bytes), static_cast<std::ptrdiff_t>(resumeData.length));
    lt::add_torrent_params params = lt::read_resume_data(span, ec);
    if (ec) {
        if (errorText) *errorText = [NSString stringWithUTF8String:ec.message().c_str()];
        return NO;
    }

    NSString *dest = [_baseSaveDir stringByAppendingPathComponent:subpath];
    params.save_path = dest.UTF8String;
    _session->async_add_torrent(std::move(params));
    return YES;
}

- (lt::torrent_handle)findHandleForHash:(NSString *)infoHash {
    if (!_session) return lt::torrent_handle();
    std::string target = infoHash.UTF8String ?: "";
    for (const auto &h : _session->get_torrents()) {
        if (!h.is_valid()) continue;
        std::string cur = hexFromInfoHashes(h.info_hashes());
        if (cur == target) return h;
    }
    return lt::torrent_handle();
}

- (void)applySelectedFileIndices:(NSArray<NSNumber *> *)selectedIndices forHash:(NSString *)infoHash {
    std::lock_guard<std::mutex> lock(_mutex);
    auto h = [self findHandleForHash:infoHash];
    if (!h.is_valid()) return;

    std::set<int> selectedSet;
    for (NSNumber *num in selectedIndices) {
        selectedSet.insert(num.intValue);
    }

    if (auto ti = h.torrent_file()) {
        int totalFiles = ti->num_files();
        std::vector<lt::download_priority_t> priorities(static_cast<size_t>(totalFiles), lt::dont_download);
        for (int i = 0; i < totalFiles; ++i) {
            if (selectedSet.count(i) > 0) {
                priorities[static_cast<size_t>(i)] = lt::default_priority;
            }
        }
        h.prioritize_files(priorities);
    }

    h.unset_flags(lt::torrent_flags::default_dont_download);
    h.unset_flags(lt::torrent_flags::paused);
    h.set_flags(lt::torrent_flags::auto_managed);
    h.resume();
}

- (void)pauseTorrentWithHash:(NSString *)infoHash {
    std::lock_guard<std::mutex> lock(_mutex);
    auto h = [self findHandleForHash:infoHash];
    if (h.is_valid()) {
        h.unset_flags(lt::torrent_flags::auto_managed);
        h.pause(lt::torrent_handle::graceful_pause);
        h.save_resume_data(lt::torrent_handle::save_info_dict);
    }
}

- (void)resumeTorrentWithHash:(NSString *)infoHash {
    std::lock_guard<std::mutex> lock(_mutex);
    auto h = [self findHandleForHash:infoHash];
    if (h.is_valid()) {
        lt::torrent_status st = h.status();
        if (_seedingDisabled && (st.is_finished || st.is_seeding)) {
            h.unset_flags(lt::torrent_flags::auto_managed);
            h.pause(lt::torrent_handle::graceful_pause);
            return;
        }
        h.set_flags(lt::torrent_flags::auto_managed);
        h.resume();
    }
}

- (void)setDisableSeedingPermanently:(BOOL)disabled {
    std::lock_guard<std::mutex> lock(_mutex);
    _seedingDisabled = disabled;
    if (!_session) return;

    lt::settings_pack pack;
    pack.set_bool(lt::settings_pack::seeding_outgoing_connections, !disabled);
    pack.set_int(lt::settings_pack::active_seeds, disabled ? 0 : 2);
    if (disabled) {
        pack.set_int(lt::settings_pack::share_ratio_limit, 0);
        pack.set_int(lt::settings_pack::seed_time_limit, 0);
        pack.set_int(lt::settings_pack::seed_time_ratio_limit, 0);
    }
    _session->apply_settings(pack);

    if (disabled) {
        for (const auto &h : _session->get_torrents()) {
            if (!h.is_valid()) continue;
            lt::torrent_status st = h.status();
            if (st.is_finished || st.is_seeding) {
                h.unset_flags(lt::torrent_flags::auto_managed);
                h.pause(lt::torrent_handle::graceful_pause);
            }
        }
    }
}

- (void)removeTorrentWithHash:(NSString *)infoHash deleteFiles:(BOOL)deleteFiles {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return;
    auto h = [self findHandleForHash:infoHash];
    if (h.is_valid()) {
        _session->remove_torrent(h, deleteFiles ? lt::session::delete_files : lt::remove_flags_t{});
    }
}

- (void)setFilePriority:(NSInteger)priority atIndex:(NSInteger)index forHash:(NSString *)infoHash {
    std::lock_guard<std::mutex> lock(_mutex);
    auto h = [self findHandleForHash:infoHash];
    if (!h.is_valid()) return;
    uint8_t clamped = static_cast<uint8_t>(std::max<NSInteger>(0, std::min<NSInteger>(7, priority)));
    h.file_priority(lt::file_index_t{static_cast<int>(index)}, lt::download_priority_t{clamped});
}

- (void)requestSaveResumeDataForHash:(NSString *)infoHash {
    std::lock_guard<std::mutex> lock(_mutex);
    auto h = [self findHandleForHash:infoHash];
    if (h.is_valid()) {
        h.save_resume_data(lt::torrent_handle::save_info_dict);
    }
}

- (void)pollAlertsWithResumeCallback:(void (^)(NSString *infoHash, NSData *resumeData))resumeCallback {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_session) return;

    std::vector<lt::alert *> alerts;
    _session->pop_alerts(&alerts);
    for (lt::alert *a : alerts) {
        if (auto *tfa = lt::alert_cast<lt::torrent_finished_alert>(a)) {
            if (_seedingDisabled && tfa->handle.is_valid()) {
                tfa->handle.unset_flags(lt::torrent_flags::auto_managed);
                tfa->handle.pause(lt::torrent_handle::graceful_pause);
                tfa->handle.save_resume_data(lt::torrent_handle::save_info_dict);
            }
        }
        if (auto *srd = lt::alert_cast<lt::save_resume_data_alert>(a)) {
            std::vector<char> buf = lt::write_resume_data_buf(srd->params);
            std::string h = hexFromInfoHashes(srd->handle.info_hashes());
            if (!buf.empty() && resumeCallback) {
                NSString *hashStr = [NSString stringWithUTF8String:h.c_str()];
                NSData *data = [NSData dataWithBytes:buf.data() length:buf.size()];
                resumeCallback(hashStr, data);
            }
        }
    }
}

- (NSArray<BoltTorrentStatus *> *)allStatuses {
    std::lock_guard<std::mutex> lock(_mutex);
    NSMutableArray<BoltTorrentStatus *> *results = [NSMutableArray array];
    if (!_session) return results;

    for (const auto &h : _session->get_torrents()) {
        if (!h.is_valid()) continue;
        lt::torrent_status st = h.status();
        if (_seedingDisabled && (st.is_finished || st.is_seeding)) {
            if ((st.flags & lt::torrent_flags::auto_managed) != lt::torrent_flags_t{} ||
                (st.flags & lt::torrent_flags::paused) == lt::torrent_flags_t{}) {
                h.unset_flags(lt::torrent_flags::auto_managed);
                h.pause(lt::torrent_handle::graceful_pause);
                h.save_resume_data(lt::torrent_handle::save_info_dict);
                st = h.status();
            }
        }

        BoltTorrentStatus *item = [[BoltTorrentStatus alloc] init];
        std::string hashStr = hexFromInfoHashes(st.info_hashes);
        item.infoHash = [NSString stringWithUTF8String:hashStr.c_str()];
        item.name = st.name.empty() ? item.infoHash : [NSString stringWithUTF8String:st.name.c_str()];
        item.totalBytes = st.total_wanted;
        item.downloadedBytes = st.total_wanted_done;
        item.downloadRate = static_cast<double>(st.download_payload_rate);
        item.uploadRate = static_cast<double>(st.upload_payload_rate);
        item.totalUploaded = st.all_time_upload;
        item.peers = st.num_peers;
        item.seeds = st.num_seeds;
        item.paused = ((st.flags & lt::torrent_flags::paused) != lt::torrent_flags_t{}) &&
                      ((st.flags & lt::torrent_flags::auto_managed) == lt::torrent_flags_t{});
        item.finished = st.is_finished || st.is_seeding;
        item.hasMetadata = st.has_metadata;
        item.stateText = stateStringForStatus(st, _seedingDisabled);

        NSMutableArray<BoltTorrentFileInfo *> *fileList = [NSMutableArray array];
        if (auto ti = h.torrent_file()) {
            const lt::file_storage &fs = ti->files();
            std::vector<int64_t> fileProg;
            h.file_progress(fileProg, lt::torrent_handle::piece_granularity);
            int numFiles = ti->num_files();
            for (int i = 0; i < numFiles; ++i) {
                lt::file_index_t idx{i};
                BoltTorrentFileInfo *fi = [[BoltTorrentFileInfo alloc] init];
                fi.index = i;
                std::string relPath = fs.file_path(idx);
                fi.path = [NSString stringWithUTF8String:relPath.c_str()];
                fi.size = fs.file_size(idx);
                fi.downloaded = (static_cast<size_t>(i) < fileProg.size()) ? fileProg[i] : 0;
                fi.priority = static_cast<NSInteger>(static_cast<uint8_t>(h.file_priority(idx)));
                [fileList addObject:fi];
            }
        }
        item.files = fileList;
        [results addObject:item];
    }
    return results;
}

- (void)shutdown {
    std::lock_guard<std::mutex> lock(_mutex);
    _session.reset();
}

@end

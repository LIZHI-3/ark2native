// H5GG native plugin for the working ARK2 "免卡密/界面优化" dylib.
// Load with:
//   var Ark2Native = h5gg.loadPlugin("Ark2Native", "ark2native.dylib");
//
// All offsets are relative to the loaded dylib base (ASLR safe).
// The plugin calls FunctionCall methods that already exist in the dylib;
// it does not contain any game code or offsets of the game itself.

#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <mach-o/dyld_images.h>
#import <mach-o/loader.h>
#import <dlfcn.h>
#include <string.h>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cerrno>
#import <string>
#include <vector>
#include <algorithm>

@protocol Ark2NativeJSExport <JSExport>
-(NSString *)ping;
-(NSString *)suicide;
JSExportAs(teleport, -(NSString *)teleport:(double)x y:(double)y z:(double)z);
-(NSString *)consoleCommand:(NSString *)cmd;
JSExportAs(ops, -(NSString *)ops:(NSString *)action arg:(NSString *)arg);
JSExportAs(bindBase, -(NSString *)bindBase:(NSString *)baseHex);
@end

static const uintptr_t kOffSuicide = 0x1f178;
static const uintptr_t kOffExecuteConsole = 0x1e5fc;
static const uintptr_t kOffFunctionCallSlot = 0x606b80;
static const uintptr_t kOffFunctionCallInstance = 0x5f0828;

// FunctionCall methods already present in the dylib (see ipa-analysis/symbols.txt).
static const uintptr_t kOffReviveDinosaur = 0x1d6a0;
static const uintptr_t kOffUnlockAllNotes = 0x1ccb8;
static const uintptr_t kOffStealAimedDino = 0x1fdc0;
static const uintptr_t kOffPickupAimedStructure = 0x20114;
static const uintptr_t kOffDestroyAimedStructure = 0x20188;
static const uintptr_t kOffRequestImplant = 0x1c190;
static const uintptr_t kOffUnclaimDino = 0x1c2e4;
static const uintptr_t kOffPickupStructure = 0x1fe34;
static const uintptr_t kOffDestroyStructure = 0x1ffa4;
static const uintptr_t kOffTeleportToPlayer = 0x1eaf0;
static const uintptr_t kOffBedTeleport = 0x1ac00;
static const uintptr_t kOffOpenInventory = 0x1fc7c;
static const uintptr_t kOffStealItems = 0x1a960;
static const uintptr_t kOffTransferItems = 0x1aab0;
static const uintptr_t kOffRequestDino = 0x1c030;
static const uintptr_t kOffRelog = 0x1d9cc;
static const uintptr_t kOffDropItems = 0x1c444;
static const uintptr_t kOffRequestItems = 0x1bc40;
static const uintptr_t kOffWhistleAggro = 0x1d898;
static const uintptr_t kOffOneClickPVE = 0x1d190;
static const uintptr_t kOffGoWhitePlatform = 0x1d404;
static const uintptr_t kOffUnclaimEnemyMultiseat = 0x1f614;
static const uintptr_t kOffMountClosestBallista = 0x1f2ac;
static const uintptr_t kOffExecuteFunctionQueue = 0x19aa8;

// Local helpers inside the same dylib (not exported as symbols).
static const uintptr_t kOffClaimDinoHelper = 0x41c9c;     // PVEDestruction "Claim" -> ServerMultiUse
static const uintptr_t kOffProcessEventCall = 0x1a758;   // FunctionCall::ProcessEventCall
static const uintptr_t kOffGetMyController = 0x22d40;    // GameUtils::GetMyController
static const uintptr_t kOffGameUtilsInstance = 0x5f61f8;
static const uintptr_t kOffServerResurrectDino = 0x305d50; // UTF-32 "ServerResurrectDino"

static uintptr_t g_explicitBase = 0;

static uintptr_t image_vm_span(uintptr_t base) {
    if (!base) return 0;
    const struct mach_header_64 *h = (const struct mach_header_64 *)base;
    if (h->magic != MH_MAGIC_64) return 0;
    uintptr_t maxEnd = 0;
    const struct load_command *lc = (const struct load_command *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if (lc->cmdsize < sizeof(struct load_command)) break;
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            uintptr_t end = (uintptr_t)(seg->vmaddr + seg->vmsize);
            if (end > maxEnd) maxEnd = end;
        }
        lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
    }
    return maxEnd;
}

static uintptr_t find_ark2_dylib_base(void) {
    if (g_explicitBase) return g_explicitBase;
    uint32_t count = _dyld_image_count();
    // TrollFools / injectors may rename injected dylibs (e.g. Frameworks/xxx_hash.dylib),
    // so the Chinese filename keywords are not reliable. Identify the working dylib by
    // its mapped size and the exact prologue words of Suicide + ExecuteConsoleCommand.
    for (uint32_t i = 0; i < count; i++) {
        uintptr_t b = (uintptr_t)_dyld_get_image_header(i);
        uintptr_t span = image_vm_span(b);
        if (span <= kOffExecuteConsole + 4 || span <= kOffSuicide + 4) continue;
        uint32_t w1 = 0, w2 = 0;
        memcpy(&w1, (const void *)(b + kOffSuicide), sizeof(w1));
        memcpy(&w2, (const void *)(b + kOffExecuteConsole), sizeof(w2));
        if (w1 == 0xd10143ff && w2 == 0xd101c3ff) return b;
    }
    static const char *keywords[] = {"LegacySource", "最新", "免卡密", "界面优化", "修复版", NULL};
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        for (int k = 0; keywords[k]; k++) {
            if (strstr(name, keywords[k])) {
                return (uintptr_t)_dyld_get_image_header(i);
            }
        }
    }
    void *sym = dlsym(RTLD_DEFAULT, "_ZN12FunctionCall7SuicideEv");
    if (sym) {
        Dl_info info;
        if (dladdr(sym, &info) && info.dli_fbase) {
            return (uintptr_t)info.dli_fbase;
        }
    }
    return 0;
}

static BOOL check_entry(uintptr_t base, uintptr_t off, uint32_t expected) {
    if (!base) return NO;
    uint32_t got = 0;
    memcpy(&got, (const void *)(base + off), sizeof(got));
    return got == expected;
}

static void *function_call_instance(uintptr_t base) {
    void *slot = NULL;
    memcpy(&slot, (const void *)(base + kOffFunctionCallSlot), sizeof(slot));
    if (slot) {
        Dl_info info;
        if (dladdr(slot, &info) && info.dli_fbase == (void *)base) {
            return slot;
        }
    }
    return (void *)(base + kOffFunctionCallInstance);
}

// The injected copy's FunctionQueue is not ticked by the injected host by default.
// FunctionCall methods only enqueue std::function lambdas, so drain the queue explicitly.
static void flush_function_queue(uintptr_t base) {
    if (!base) return;
    typedef void (*FlushFn)(void);
    ((FlushFn)(base + kOffExecuteFunctionQueue))();
}

static NSString *exec_console(uintptr_t base, NSString *command) {
    if (!command || command.length == 0) return @"ERROR: empty command";
    if (!check_entry(base, kOffExecuteConsole, 0xd101c3ff)) {
        return @"ERROR: dylib version mismatch (ExecuteConsoleCommand)";
    }
    typedef void (*ExecFn)(void *, std::string);
    ExecFn fn = (ExecFn)(base + kOffExecuteConsole);
    fn(function_call_instance(base), std::string([command UTF8String]));
    flush_function_queue(base);
    return [NSString stringWithFormat:@"sent: %@", command];
}

static BOOL parse_u64(NSString *s, uint64_t *out) {
    if (!s || s.length == 0 || !out) return NO;
    const char *c = [s UTF8String];
    if (!c || !*c) return NO;
    errno = 0;
    char *end = NULL;
    unsigned long long v = strtoull(c, &end, 0);
    if (errno != 0 || end == c) return NO;
    while (end && (*end == ' ' || *end == '\t' || *end == '\n' || *end == '\r')) end++;
    if (end && *end != 0) return NO;
    *out = (uint64_t)v;
    return YES;
}

static BOOL valid_actor(uint64_t p) {
    // ARK actors seen on-device are in the 0x1xxxxxxxx / 0x2xxxxxxxx range.
    return p > 0x100000000ULL && p < 0x5000000000ULL;
}

static void call_instance_void(uintptr_t base, uintptr_t off) {
    typedef void (*Fn)(void *);
    ((Fn)(base + off))(function_call_instance(base));
    flush_function_queue(base);
}

static void call_instance_ptr(uintptr_t base, uintptr_t off, uint64_t p) {
    typedef void (*Fn)(void *, void *);
    ((Fn)(base + off))(function_call_instance(base), (void *)(uintptr_t)p);
    flush_function_queue(base);
}

static void call_instance_u64(uintptr_t base, uintptr_t off, uint64_t v) {
    typedef void (*Fn)(void *, uint64_t);
    ((Fn)(base + off))(function_call_instance(base), v);
    flush_function_queue(base);
}

static void call_instance_int(uintptr_t base, uintptr_t off, int v) {
    typedef void (*Fn)(void *, int);
    ((Fn)(base + off))(function_call_instance(base), v);
    flush_function_queue(base);
}

@interface Ark2Native : NSObject <Ark2NativeJSExport>
@end

@implementation Ark2Native

-(NSString *)ping {
    uintptr_t base = find_ark2_dylib_base();
    if (!base) return @"ERROR: ARK2 native dylib not found";
    if (!check_entry(base, kOffSuicide, 0xd10143ff)) {
        return @"ERROR: dylib version mismatch (Suicide)";
    }
    if (!check_entry(base, kOffExecuteConsole, 0xd101c3ff)) {
        return @"ERROR: dylib version mismatch (ExecuteConsoleCommand)";
    }
    return [NSString stringWithFormat:@"module base=0x%lx fc=0x%lx actions=24",
            (unsigned long)base, (unsigned long)function_call_instance(base)];
}

-(NSString *)suicide {
    uintptr_t base = find_ark2_dylib_base();
    if (!base) return @"ERROR: ARK2 native dylib not found";
    if (!check_entry(base, kOffSuicide, 0xd10143ff)) {
        return @"ERROR: dylib version mismatch (Suicide)";
    }
    call_instance_void(base, kOffSuicide);
    return @"ServerSuicide queued";
}

-(NSString *)teleport:(double)x y:(double)y z:(double)z {
    uintptr_t base = find_ark2_dylib_base();
    if (!base) return @"ERROR: ARK2 native dylib not found";
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) {
        return @"ERROR: invalid coordinates";
    }
    NSString *cmd = [NSString stringWithFormat:@"SPI %.0f %.0f %.0f 0", x, y, z];
    return exec_console(base, cmd);
}

-(NSString *)consoleCommand:(NSString *)cmd {
    uintptr_t base = find_ark2_dylib_base();
    if (!base) return @"ERROR: ARK2 native dylib not found";
    return exec_console(base, cmd);
}

// Allows the H5GG script to pass the base address of the working dylib
// (ark2Toolkit.getBases().legacyBase) when dyld image enumeration is unavailable.
-(NSString *)bindBase:(NSString *)baseHex {
    uint64_t v = 0;
    if (!parse_u64(baseHex ?: @"", &v) || v < 0x100000000ULL) return @"ERROR: invalid base";
    g_explicitBase = (uintptr_t)v;
    return [NSString stringWithFormat:@"bound base=0x%llx", (unsigned long long)v];
}

// Generic native action dispatcher used by ark2_toolkit_ops.html.
// arg is an actor pointer as hex/decimal string, or a number string for bedTeleport.
-(NSString *)ops:(NSString *)action arg:(NSString *)arg {
    uintptr_t base = find_ark2_dylib_base();
    if (!base) return @"ERROR: ARK2 native dylib not found";
    if (!check_entry(base, kOffSuicide, 0xd10143ff)) {
        return @"ERROR: dylib version mismatch (Suicide)";
    }
    if (!action) return @"ERROR: empty action";
    NSString *a = [action lowercaseString];

    uint64_t ptr = 0;
    BOOL hasPtr = parse_u64(arg ?: @"", &ptr);

    // --- no-argument actions ---
    if ([a isEqualToString:@"revive"]) {
        call_instance_void(base, kOffReviveDinosaur);
        return @"queued: ReviveDinosaur (HUD target)";
    }
    if ([a isEqualToString:@"unlocknotes"] || [a isEqualToString:@"unlockallnotes"]) {
        call_instance_void(base, kOffUnlockAllNotes);
        return @"queued: UnlockAllNotes";
    }
    if ([a isEqualToString:@"stealaimeddino"]) {
        call_instance_void(base, kOffStealAimedDino);
        return @"queued: StealAimedDino";
    }
    if ([a isEqualToString:@"pickupaimedstructure"]) {
        call_instance_void(base, kOffPickupAimedStructure);
        return @"queued: PickupAimedStructure";
    }
    if ([a isEqualToString:@"destroyaimedstructure"]) {
        call_instance_void(base, kOffDestroyAimedStructure);
        return @"queued: DestroyAimedStructure";
    }
    if ([a isEqualToString:@"unclaimenemymultiseat"]) {
        call_instance_void(base, kOffUnclaimEnemyMultiseat);
        return @"queued: UnclaimEnemyMultiseatDinos";
    }
    if ([a isEqualToString:@"dropitems"]) {
        call_instance_void(base, kOffDropItems);
        return @"queued: DropItems";
    }
    if ([a isEqualToString:@"requestitems"]) {
        call_instance_void(base, kOffRequestItems);
        return @"queued: RequestItems";
    }
    if ([a isEqualToString:@"whistleaggro"]) {
        call_instance_void(base, kOffWhistleAggro);
        return @"queued: WhistleAggressive";
    }
    if ([a isEqualToString:@"oneclickpve"]) {
        call_instance_void(base, kOffOneClickPVE);
        return @"queued: OneClickPVE";
    }
    if ([a isEqualToString:@"gowhiteplatform"]) {
        call_instance_void(base, kOffGoWhitePlatform);
        return @"queued: GoToWhitePlatform";
    }
    if ([a isEqualToString:@"mountclosestballista"]) {
        call_instance_void(base, kOffMountClosestBallista);
        return @"queued: MountClosestBallista";
    }
    if ([a isEqualToString:@"relog"]) {
        call_instance_void(base, kOffRelog);
        return @"queued: Relog";
    }

    // --- actions that need a target actor pointer ---
    if ([a isEqualToString:@"requestimplant"]) {
        if (!valid_actor(ptr)) return @"ERROR: 请先选中一只恐龙（actor 无效）";
        call_instance_ptr(base, kOffRequestImplant, ptr);
        return [NSString stringWithFormat:@"queued: RequestImplant @0x%llx（拔芯片/标记芯片）", ptr];
    }
    if ([a isEqualToString:@"unclaimdino"]) {
        if (!valid_actor(ptr)) return @"ERROR: 请先选中一只恐龙（actor 无效）";
        call_instance_ptr(base, kOffUnclaimDino, ptr);
        return [NSString stringWithFormat:@"queued: UnclaimDino @0x%llx（取消认领/尝试偷取）", ptr];
    }
    if ([a isEqualToString:@"claimdino"]) {
        if (!valid_actor(ptr)) return @"ERROR: 请先选中一只恐龙（actor 无效）";
        typedef void (*ClaimFn)(void *);
        ((ClaimFn)(base + kOffClaimDinoHelper))((void *)(uintptr_t)ptr);
        flush_function_queue(base);
        return [NSString stringWithFormat:@"sent: ClaimDino @0x%llx（ServerMultiUse）", ptr];
    }
    if ([a isEqualToString:@"destroystructure"]) {
        if (!valid_actor(ptr)) return @"ERROR: 请先选中一个建筑（actor 无效）";
        call_instance_ptr(base, kOffDestroyStructure, ptr);
        return [NSString stringWithFormat:@"queued: DestroyStructure @0x%llx（秒拆/ServerMultiUse）", ptr];
    }
    if ([a isEqualToString:@"pickupstructure"]) {
        if (!valid_actor(ptr)) return @"ERROR: 请先选中一个建筑（actor 无效）";
        call_instance_ptr(base, kOffPickupStructure, ptr);
        return [NSString stringWithFormat:@"queued: PickupStructure @0x%llx（拾取/ServerMultiUse）", ptr];
    }
    if ([a isEqualToString:@"openinventory"]) {
        if (!valid_actor(ptr)) return @"ERROR: actor 无效";
        call_instance_ptr(base, kOffOpenInventory, ptr);
        return [NSString stringWithFormat:@"queued: OpenInventory @0x%llx", ptr];
    }
    if ([a isEqualToString:@"stealitems"]) {
        if (!valid_actor(ptr)) return @"ERROR: actor 无效";
        call_instance_ptr(base, kOffStealItems, ptr);
        return [NSString stringWithFormat:@"queued: StealItems @0x%llx", ptr];
    }
    if ([a isEqualToString:@"transferitems"]) {
        if (!valid_actor(ptr)) return @"ERROR: actor 无效";
        call_instance_ptr(base, kOffTransferItems, ptr);
        return [NSString stringWithFormat:@"queued: TransferItems @0x%llx", ptr];
    }
    if ([a isEqualToString:@"requestdino"]) {
        if (!valid_actor(ptr)) return @"ERROR: actor 无效";
        call_instance_ptr(base, kOffRequestDino, ptr);
        return [NSString stringWithFormat:@"queued: RequestDino @0x%llx", ptr];
    }
    if ([a isEqualToString:@"teleporttoplayer"]) {
        if (!valid_actor(ptr)) return @"ERROR: actor 无效";
        call_instance_u64(base, kOffTeleportToPlayer, ptr);
        return [NSString stringWithFormat:@"sent: ServerTeleportToPlayerLocation @0x%llx", ptr];
    }
    if ([a isEqualToString:@"bedteleport"]) {
        if (!hasPtr) return @"ERROR: bed id 无效";
        call_instance_int(base, kOffBedTeleport, (int)ptr);
        return [NSString stringWithFormat:@"queued: BedTeleport %d", (int)ptr];
    }
    if ([a isEqualToString:@"reviveactor"]) {
        if (!valid_actor(ptr)) return @"ERROR: 请先选中一只恐龙（actor 无效）";
        // Replicate the dylib's ReviveDinosaur worker for a specific dino actor:
        // dino id at actor+0xAE0 -> ProcessEventCall(controller, "ServerResurrectDino", &id).
        int32_t dinoId = 0;
        memcpy(&dinoId, (const void *)(uintptr_t)(ptr + 0xae0), sizeof(dinoId));
        if (dinoId == 0) return @"ERROR: 该目标没有有效的 DinoID（actor+0xAE0=0）";
        void *gu = NULL;
        memcpy(&gu, (const void *)(base + kOffGameUtilsInstance), sizeof(gu));
        if (!gu) return @"ERROR: GameUtils 实例为空";
        typedef void *(*GetControllerFn)(void *);
        void *controller = ((GetControllerFn)(base + kOffGetMyController))(gu);
        if (!controller) return @"ERROR: 当前不在游戏中（controller 为空）";
        typedef void (*ProcessEventFn)(void *, void *, void *, void *);
        ((ProcessEventFn)(base + kOffProcessEventCall))(
            function_call_instance(base), controller,
            (void *)(base + kOffServerResurrectDino), &dinoId);
        return [NSString stringWithFormat:@"sent: ServerResurrectDino id=%d (actor=0x%llx)", dinoId, ptr];
    }
    return [NSString stringWithFormat:@"ERROR: unknown action '%@'", action];
}

@end

// ============================================================================
// Native injected UI (UIKit). TrollFools injects this dylib; no H5GG needed.
// ============================================================================

struct NativeCamera {
    bool ok;
    float x, y, z;
};

struct NativeTarget {
    uint64_t actor;
    std::string cls;
    std::string kind;
    std::string display;
    float distance;
};

static std::vector<NativeTarget> g_uiTargets;
static uint64_t g_uiSelectedActor = 0;
static std::string g_uiSelectedKind;
static NSString *g_uiLastMessage = @"点「刷新目标」扫描附近恐龙、建筑和玩家";

static bool ark_valid_ptr(uint64_t p) {
    return p > 0x10000ULL && p < 0x0000800000000000ULL;
}

static uint64_t ark_read_u64(uint64_t addr) {
    uint64_t v = 0;
    if (!ark_valid_ptr(addr)) return 0;
    memcpy(&v, (const void *)(uintptr_t)addr, sizeof(v));
    return v;
}

static int32_t ark_read_i32(uint64_t addr) {
    int32_t v = 0;
    if (!ark_valid_ptr(addr)) return 0;
    memcpy(&v, (const void *)(uintptr_t)addr, sizeof(v));
    return v;
}

static float ark_read_f32(uint64_t addr) {
    float v = 0;
    if (!ark_valid_ptr(addr)) return 0;
    memcpy(&v, (const void *)(uintptr_t)addr, sizeof(v));
    return v;
}

static std::string ark_lower(const std::string &in) {
    std::string out = in;
    for (size_t i = 0; i < out.size(); i++) {
        unsigned char c = (unsigned char)out[i];
        if (c >= 'A' && c <= 'Z') out[i] = (char)(c + 32);
    }
    return out;
}

static bool ark_contains_ci(const std::string &hay, const char *needle) {
    std::string h = ark_lower(hay);
    std::string n = ark_lower(std::string(needle));
    return h.find(n) != std::string::npos;
}

static bool ark_ends_ci(const std::string &s, const char *suffix) {
    std::string a = ark_lower(s), b = ark_lower(std::string(suffix));
    return a.size() >= b.size() && a.compare(a.size() - b.size(), b.size(), b) == 0;
}

static uintptr_t ark_main_executable_base(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "/ShooterGame.app/ShooterGame")) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

// World/Actors/camera globals live in the game's LegacySource.dylib.
// The complete cheat dylib is a separate image and supplies FunctionCall.
static uintptr_t ark_legacy_world_base(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        size_t n = strlen(name);
        const char *tail = "/LegacySource.dylib";
        size_t t = strlen(tail);
        if (n >= t && strcmp(name + n - t, tail) == 0) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

static void ark_append_utf8(std::string &out, uint32_t cp) {
    if (cp < 0x80) out.push_back((char)cp);
    else if (cp < 0x800) {
        out.push_back((char)(0xC0 | (cp >> 6)));
        out.push_back((char)(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
        out.push_back((char)(0xE0 | (cp >> 12)));
        out.push_back((char)(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back((char)(0x80 | (cp & 0x3F)));
    } else {
        out.push_back((char)(0xF0 | (cp >> 18)));
        out.push_back((char)(0x80 | ((cp >> 12) & 0x3F)));
        out.push_back((char)(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back((char)(0x80 | (cp & 0x3F)));
    }
}

// UE4 FName entry lookup for this ShooterGame build (GNames RVA 0x4103a98).
static std::string ark_fname(uint64_t raw) {
    std::string out;
    uint32_t index = (uint32_t)(raw & 0xffffffffULL);
    if (!index) return out;
    uintptr_t mainBase = ark_main_executable_base();
    if (!mainBase) return out;
    uint64_t table = ark_read_u64((uint64_t)mainBase + 0x4103a98ULL);
    if (!ark_valid_ptr(table)) return out;
    uint64_t block = ark_read_u64(table + (uint64_t)(index / 0x4000) * 8ULL);
    if (!ark_valid_ptr(block)) return out;
    uint64_t entry = ark_read_u64(block + (uint64_t)(index % 0x4000) * 8ULL);
    if (!ark_valid_ptr(entry)) return out;
    int32_t flags = ark_read_i32(entry);
    bool wide = (flags & 1) != 0;
    if (wide) {
        for (int i = 0; i < 80; i++) {
            uint32_t cp = (uint32_t)ark_read_i32(entry + 0x10ULL + (uint64_t)i * 4ULL);
            if (!cp) break;
            ark_append_utf8(out, cp);
        }
    } else {
        for (int i = 0; i < 80; i++) {
            unsigned char c = 0;
            memcpy(&c, (const void *)(uintptr_t)(entry + 0x10ULL + (uint64_t)i), 1);
            if (!c) break;
            out.push_back((char)c);
        }
    }
    return out;
}

static std::string ark_class_name(uint64_t actor) {
    uint64_t cls = ark_read_u64(actor + 0x10ULL);
    if (!ark_valid_ptr(cls)) return std::string();
    return ark_fname(ark_read_u64(cls + 0x18ULL));
}

static bool ark_is_player_class(const std::string &name) {
    return ark_contains_ci(name, "PlayerPawn") || ark_contains_ci(name, "PlayerCharacter");
}

static bool ark_is_dino_class(const std::string &name) {
    return !ark_is_player_class(name) && ark_contains_ci(name, "_Character_BP");
}

static bool ark_is_structure_class(const std::string &name) {
    static const char *exclude[] = {
        "Character", "Pawn", "Weapon", "Weap", "Projectile", "Emitter", "Volume",
        "StaticMeshActor", "Note_", "Blueprint", "Matinee", "FX", "Buff", "Icon",
        "Egg", "DroppedItem", "SupplyCrate", "Player", "Trail", "Effect", "Sound",
        "Light", "Camera", "DeathItem", NULL
    };
    for (int i = 0; exclude[i]; i++) if (ark_contains_ci(name, exclude[i])) return false;
    static const char *include[] = {
        "Structure", "Wall", "Floor", "Ceiling", "Door", "Hatch", "Gate", "Pillar",
        "Stairs", "Ramp", "Roof", "Foundation", "Fence", "Railing", "Ladder", "Window",
        "Turret", "Vault", "Bed", "Forge", "Smithy", "Fabricator", "ChemBench",
        "Campfire", "Fireplace", "Generator", "Cable", "Pipe", "Outlet", "Junction",
        "Vending", "Storage", "Cage", "Trough", "Grill", "CropPlot", "Elevator",
        "Catapult", "Ballista", "Minigun", "Refrigerator", "AirCon", "Mortar", "CookingPot",
        "PreservingBin", "Sign", "Billboard", "Behemoth", "Trap", "Taxidermy", "BunkBed",
        "SimpleBed", "Raft", "Shield", "Saddle", "Platform", "DinoGate", "Electric",
        "Industrial", "Tek", "Cryo", "Dedicated", "Loadout", "SleepingBag", "Bench",
        "Safe", "Chest", "Fridge", "Cooler", NULL
    };
    for (int i = 0; include[i]; i++) if (ark_contains_ci(name, include[i])) return true;
    return false;
}

static std::string ark_display_name(std::string name) {
    if (ark_ends_ci(name, "_Character_BP_C")) name.resize(name.size() - 16);
    else if (ark_ends_ci(name, "_Character_BP")) name.resize(name.size() - 13);
    else if (ark_ends_ci(name, "_C")) name.resize(name.size() - 2);
    for (size_t i = 0; i < name.size(); i++) if (name[i] == '_') name[i] = ' ';
    return name.empty() ? std::string("Unknown") : name;
}

static NativeCamera ark_camera_from_legacy(uintptr_t legacyBase) {
    NativeCamera cam = {false, 0, 0, 0};
    if (!legacyBase) return cam;
    uint64_t world = ark_read_u64((uint64_t)legacyBase + 0x51a530ULL);
    if (!ark_valid_ptr(world)) return cam;
    uint64_t gameInstance = ark_read_u64(world + 0x1a8ULL);
    if (!ark_valid_ptr(gameInstance)) return cam;
    uint64_t localPlayers = ark_read_u64(gameInstance + 0x38ULL);
    if (!ark_valid_ptr(localPlayers)) return cam;
    uint64_t localPlayer = ark_read_u64(localPlayers);
    if (!ark_valid_ptr(localPlayer)) return cam;
    uint64_t pc = ark_read_u64(localPlayer + 0x30ULL);
    if (!ark_valid_ptr(pc)) return cam;
    uint64_t camMgr = ark_read_u64(pc + 0x660ULL);
    if (!ark_valid_ptr(camMgr)) return cam;
    static const uint64_t candidates[] = {0x1700, 0xbe0};
    for (int i = 0; i < 2; i++) {
        uint64_t a = camMgr + candidates[i];
        float x = ark_read_f32(a), y = ark_read_f32(a + 4), z = ark_read_f32(a + 8);
        float pitch = ark_read_f32(a + 0xc), yaw = ark_read_f32(a + 0x10);
        float roll = ark_read_f32(a + 0x14), fov = ark_read_f32(a + 0x28);
        if (std::isfinite(x) && std::isfinite(y) && std::isfinite(z) &&
            std::isfinite(pitch) && std::isfinite(yaw) && std::isfinite(roll) &&
            std::isfinite(fov) && fov > 20 && fov < 359 &&
            std::fabs(x) < 5e6 && std::fabs(y) < 5e6 && std::fabs(z) < 5e6) {
            cam.ok = true; cam.x = x; cam.y = y; cam.z = z;
            return cam;
        }
    }
    return cam;
}

static uint64_t ark_local_player_actor(uint64_t arr, uint32_t count, const NativeCamera &cam) {
    uint64_t best = 0;
    double bestD2 = 1e300;
    for (uint32_t i = 0; i < count; i++) {
        uint64_t a = ark_read_u64(arr + (uint64_t)i * 8ULL);
        if (!ark_valid_ptr(a)) continue;
        std::string nm = ark_class_name(a);
        if (!ark_is_player_class(nm)) continue;
        uint64_t root = ark_read_u64(a + 0x2c8ULL);
        if (!ark_valid_ptr(root)) continue;
        float x = ark_read_f32(root + 0x290ULL), y = ark_read_f32(root + 0x294ULL), z = ark_read_f32(root + 0x298ULL);
        if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) continue;
        double dx = x - cam.x, dy = y - cam.y, dz = z - cam.z;
        double d2 = dx * dx + dy * dy + dz * dz;
        if (d2 < bestD2) { bestD2 = d2; best = a; }
    }
    return best;
}

static std::vector<NativeTarget> ark_scan_native_targets(void) {
    std::vector<NativeTarget> out;
    // Use the actual LegacySource image, not the injected FunctionCall dylib.
    uintptr_t legacy = ark_legacy_world_base();
    if (!legacy) return out;
    NativeCamera cam = ark_camera_from_legacy(legacy);
    if (!cam.ok) return out;
    uint64_t world = ark_read_u64((uint64_t)legacy + 0x51a530ULL);
    uint64_t level = ark_read_u64(world + 0x58ULL);
    if (!ark_valid_ptr(level)) return out;
    uint64_t arr = ark_read_u64(level + 0xa0ULL);
    uint64_t cq = ark_read_u64(level + 0xa8ULL);
    uint32_t count = (uint32_t)(cq & 0xffffffffULL);
    if (!ark_valid_ptr(arr) || count < 1 || count > 50000) return out;
    uint64_t self = ark_local_player_actor(arr, count, cam);
    for (uint32_t i = 0; i < count; i++) {
        uint64_t actor = ark_read_u64(arr + (uint64_t)i * 8ULL);
        if (!ark_valid_ptr(actor) || actor == self) continue;
        std::string cls = ark_class_name(actor);
        if (cls.empty()) continue;
        std::string kind;
        if (ark_is_player_class(cls)) kind = "player";
        else if (ark_is_dino_class(cls)) kind = "dino";
        else if (ark_is_structure_class(cls)) kind = "structure";
        else continue;
        uint64_t root = ark_read_u64(actor + 0x2c8ULL);
        if (!ark_valid_ptr(root)) continue;
        float x = ark_read_f32(root + 0x290ULL), y = ark_read_f32(root + 0x294ULL), z = ark_read_f32(root + 0x298ULL);
        if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) ||
            std::fabs(x) >= 5e6 || std::fabs(y) >= 5e6 || std::fabs(z) >= 5e6) continue;
        double dx = x - cam.x, dy = y - cam.y, dz = z - cam.z;
        float dist = (float)(std::sqrt(dx * dx + dy * dy + dz * dz) / 100.0);
        if (dist > 400.0f) continue;
        NativeTarget t;
        t.actor = actor;
        t.cls = cls;
        t.kind = kind;
        t.display = ark_display_name(cls);
        t.distance = dist;
        out.push_back(t);
    }
    std::sort(out.begin(), out.end(), [](const NativeTarget &a, const NativeTarget &b) { return a.distance < b.distance; });
    return out;
}

@interface Ark2ActionButton : UIButton
@property (nonatomic, copy) NSString *actionName;
@property (nonatomic, copy) NSString *argMode;
@end

@implementation Ark2ActionButton
@end

@interface Ark2PassthroughView : UIView
@end

@implementation Ark2PassthroughView
-(UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return v == self ? nil : v;
}
@end

@interface Ark2NativeUI : NSObject {
    Ark2PassthroughView *_overlay;
    UIButton *_fab;
    UIView *_panel;
    UIScrollView *_scroll;
    UIStackView *_stack;
    UILabel *_statusLabel;
    Ark2Native *_api;
    int _installAttempts;
}
+ (instancetype)shared;
- (void)install;
-(UIColor *)cyanColor;
-(UIColor *)panelColor;
-(UIColor *)lineColor;
-(UILabel *)labelWithText:(NSString *)text size:(CGFloat)size color:(UIColor *)color bold:(BOOL)bold;
-(UIButton *)plainButton:(NSString *)title action:(SEL)sel;
-(Ark2ActionButton *)actionButton:(NSString *)title action:(NSString *)action mode:(NSString *)mode;
-(void)refreshTargets;
-(void)togglePanel;
-(void)handleDrag:(UIPanGestureRecognizer *)g;
-(void)clearStack;
-(void)addSection:(NSString *)title;
-(void)rebuild;
-(void)refreshTapped;
-(void)targetTapped:(UIButton *)b;
-(void)actionTapped:(Ark2ActionButton *)b;
@end

@implementation Ark2NativeUI

+ (instancetype)shared {
    static Ark2NativeUI *gShared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gShared = [[Ark2NativeUI alloc] init]; });
    return gShared;
}

-(UIColor *)cyanColor { return [UIColor colorWithRed:0.31 green:0.89 blue:0.96 alpha:1.0]; }
-(UIColor *)panelColor { return [UIColor colorWithRed:0.035 green:0.075 blue:0.10 alpha:0.96]; }
-(UIColor *)lineColor { return [UIColor colorWithRed:0.22 green:0.55 blue:0.63 alpha:0.9]; }

-(UILabel *)labelWithText:(NSString *)text size:(CGFloat)size color:(UIColor *)color bold:(BOOL)bold {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.textColor = color;
    l.numberOfLines = 0;
    l.font = bold ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    return l;
}

-(UIButton *)plainButton:(NSString *)title action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleColor:[self cyanColor] forState:UIControlStateHighlighted];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    b.backgroundColor = [UIColor colorWithRed:0.08 green:0.20 blue:0.24 alpha:0.96];
    b.layer.cornerRadius = 7;
    b.layer.borderColor = [self lineColor].CGColor;
    b.layer.borderWidth = 1.0;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:36].active = YES;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

-(Ark2ActionButton *)actionButton:(NSString *)title action:(NSString *)action mode:(NSString *)mode {
    Ark2ActionButton *b = [[Ark2ActionButton alloc] init];
    b.actionName = action;
    b.argMode = mode;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleColor:[self cyanColor] forState:UIControlStateHighlighted];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    b.backgroundColor = [UIColor colorWithRed:0.075 green:0.21 blue:0.25 alpha:0.98];
    b.layer.cornerRadius = 7;
    b.layer.borderColor = [self lineColor].CGColor;
    b.layer.borderWidth = 1.0;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:36].active = YES;
    [b addTarget:self action:@selector(actionTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

-(void)install {
    if (_overlay) return;
    UIWindow *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.isKeyWindow) { host = w; break; }
    }
    if (!host) host = UIApplication.sharedApplication.windows.firstObject;
    if (!host) {
        if (_installAttempts++ < 40) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self install]; });
        }
        return;
    }
    _api = [[Ark2Native alloc] init];
    _overlay = [[Ark2PassthroughView alloc] initWithFrame:host.bounds];
    _overlay.backgroundColor = [UIColor clearColor];
    _overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:_overlay];

    _fab = [UIButton buttonWithType:UIButtonTypeCustom];
    _fab.frame = CGRectMake(20, 92, 58, 58);
    _fab.layer.cornerRadius = 29;
    _fab.backgroundColor = [UIColor colorWithRed:0.04 green:0.13 blue:0.17 alpha:0.94];
    _fab.layer.borderWidth = 2.0;
    _fab.layer.borderColor = [self cyanColor].CGColor;
    _fab.tintColor = [self cyanColor];
    UIImage *icon = [UIImage systemImageNamed:@"wrench.and.screwdriver.fill"];
    if (icon) [_fab setImage:icon forState:UIControlStateNormal];
    else [_fab setTitle:@"A2" forState:UIControlStateNormal];
    [_fab addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDrag:)];
    [_fab addGestureRecognizer:pan];
    [_overlay addSubview:_fab];

    CGFloat w = std::min<CGFloat>(352, std::max<CGFloat>(280, host.bounds.size.width - 96));
    CGFloat h = std::min<CGFloat>(610, std::max<CGFloat>(260, host.bounds.size.height - 82));
    _panel = [[UIView alloc] initWithFrame:CGRectMake(std::max<CGFloat>(8, host.bounds.size.width - w - 12), 60, w, h)];
    _panel.backgroundColor = [self panelColor];
    _panel.layer.cornerRadius = 14;
    _panel.layer.borderWidth = 1.0;
    _panel.layer.borderColor = [self lineColor].CGColor;
    _panel.clipsToBounds = YES;
    _panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleHeight;
    _panel.hidden = YES;
    [_overlay addSubview:_panel];

    _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.alwaysBounceVertical = YES;
    [_panel addSubview:_scroll];

    _stack = [[UIStackView alloc] init];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.alignment = UIStackViewAlignmentFill;
    _stack.spacing = 7;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [_stack.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:12],
        [_stack.leadingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.leadingAnchor constant:12],
        [_stack.trailingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.trailingAnchor constant:-12],
        [_stack.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-12],
        [_stack.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor constant:-24]
    ]];
    [self rebuild];
}

-(void)refreshTargets {
    g_uiTargets = ark_scan_native_targets();
    if (g_uiSelectedActor) {
        bool still = false;
        for (size_t i = 0; i < g_uiTargets.size(); i++) if (g_uiTargets[i].actor == g_uiSelectedActor) { still = true; break; }
        if (!still) { g_uiSelectedActor = 0; g_uiSelectedKind.clear(); }
    }
    uintptr_t fbase = find_ark2_dylib_base();
    bool fbaseOK = fbase && check_entry(fbase, kOffSuicide, 0xd10143ff) &&
                   check_entry(fbase, kOffExecuteConsole, 0xd101c3ff);
    uintptr_t wbase = ark_legacy_world_base();
    if (!fbaseOK) g_uiLastMessage = @"未找到完整功能库：FunctionCall 入口校验失败，请确认 6.45MB 完整版已注入";
    else if (!wbase) g_uiLastMessage = @"未找到世界库 LegacySource.dylib：无法读取 World/Actors";
    else if (g_uiTargets.empty()) g_uiLastMessage = @"扫描完成：400m 内没有可操作目标";
    else g_uiLastMessage = [NSString stringWithFormat:@"扫描完成：找到 %lu 个目标，点一行选中", (unsigned long)g_uiTargets.size()];
    [self rebuild];
}

-(void)togglePanel {
    _panel.hidden = !_panel.hidden;
    if (!_panel.hidden) {
        if (g_uiTargets.empty()) [self refreshTargets];
        else [self rebuild];
    }
}

-(void)handleDrag:(UIPanGestureRecognizer *)g {
    CGPoint p = [g translationInView:_overlay];
    _fab.center = CGPointMake(_fab.center.x + p.x, _fab.center.y + p.y);
    [g setTranslation:CGPointMake(0, 0) inView:_overlay];
}

-(void)clearStack {
    NSArray *views = [_stack.arrangedSubviews copy];
    for (UIView *v in views) {
        [_stack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
}

-(void)addSection:(NSString *)title {
    UILabel *l = [self labelWithText:title size:12 color:[self cyanColor] bold:YES];
    [_stack addArrangedSubview:l];
}

-(void)rebuild {
    [self clearStack];
    UILabel *title = [self labelWithText:@"Ark2Native · 原生增强 v3" size:20 color:[self cyanColor] bold:YES];
    [_stack addArrangedSubview:title];
    uintptr_t base = find_ark2_dylib_base();
    uintptr_t worldBase = ark_legacy_world_base();
    bool baseOK = base && check_entry(base, kOffSuicide, 0xd10143ff) &&
                  check_entry(base, kOffExecuteConsole, 0xd101c3ff);
    NSString *sel = g_uiSelectedActor ? [NSString stringWithFormat:@"%s @0x%llx", g_uiSelectedKind.c_str(), (unsigned long long)g_uiSelectedActor] : @"未选择";
    NSString *fbaseText = base ? [NSString stringWithFormat:@"0x%lx%@", (unsigned long)base, baseOK ? @" ✓" : @" (校验失败)"] : @"未找到";
    NSString *wbaseText = worldBase ? [NSString stringWithFormat:@"0x%lx", (unsigned long)worldBase] : @"未找到";
    NSString *status = [NSString stringWithFormat:@"功能库: %@ · 世界库: %@ · 附近目标: %lu\n当前目标: %@\n%@",
                        fbaseText, wbaseText,
                        (unsigned long)g_uiTargets.size(), sel, g_uiLastMessage ?: @""];
    _statusLabel = [self labelWithText:status size:13 color:[UIColor colorWithWhite:0.92 alpha:1.0] bold:NO];
    [_stack addArrangedSubview:_statusLabel];
    UIButton *refresh = [self plainButton:@"刷新附近目标（恐龙 / 建筑 / 玩家）" action:@selector(refreshTapped)];
    [_stack addArrangedSubview:refresh];

    [self addSection:@"点一行选中目标（最多显示最近 12 个）"];
    NSInteger shown = std::min<NSInteger>((NSInteger)g_uiTargets.size(), 12);
    for (NSInteger i = 0; i < shown; i++) {
        const NativeTarget &t = g_uiTargets[(size_t)i];
        NSString *kind = [NSString stringWithUTF8String:t.kind.c_str()];
        NSString *disp = [NSString stringWithUTF8String:t.display.c_str()];
        NSString *line = [NSString stringWithFormat:@"%@ [%@] %.0fm  %@0x%llx", disp, kind, t.distance,
                          g_uiSelectedActor == t.actor ? @"● " : @"", (unsigned long long)t.actor];
        UIButton *b = [self plainButton:line action:@selector(targetTapped:)];
        b.tag = i;
        if (g_uiSelectedActor == t.actor) {
            b.backgroundColor = [UIColor colorWithRed:0.10 green:0.36 blue:0.42 alpha:0.98];
            b.layer.borderColor = [self cyanColor].CGColor;
        }
        [_stack addArrangedSubview:b];
    }
    if (!shown) [_stack addArrangedSubview:[self labelWithText:@"（无目标）" size:13 color:[UIColor grayColor] bold:NO]];

    [self addSection:@"选中恐龙后执行"];
    [_stack addArrangedSubview:[self actionButton:@"复活选中恐龙" action:@"reviveactor" mode:@"dino"]];
    [_stack addArrangedSubview:[self actionButton:@"拔芯片" action:@"requestimplant" mode:@"dino"]];
    [_stack addArrangedSubview:[self actionButton:@"强制认领" action:@"claimdino" mode:@"dino"]];
    [_stack addArrangedSubview:[self actionButton:@"偷取 / 取消认领" action:@"unclaimdino" mode:@"dino"]];
    [_stack addArrangedSubview:[self actionButton:@"请求驯服中的恐龙" action:@"requestdino" mode:@"dino"]];

    [self addSection:@"选中建筑后执行"];
    [_stack addArrangedSubview:[self actionButton:@"秒拆建筑" action:@"destroystructure" mode:@"structure"]];
    [_stack addArrangedSubview:[self actionButton:@"拾取建筑" action:@"pickupstructure" mode:@"structure"]];
    [_stack addArrangedSubview:[self actionButton:@"打开库存" action:@"openinventory" mode:@"structure"]];
    [_stack addArrangedSubview:[self actionButton:@"偷取物品" action:@"stealitems" mode:@"structure"]];
    [_stack addArrangedSubview:[self actionButton:@"转移物品" action:@"transferitems" mode:@"structure"]];

    [self addSection:@"选中玩家后执行"];
    [_stack addArrangedSubview:[self actionButton:@"传送到该玩家" action:@"teleporttoplayer" mode:@"player"]];

    [self addSection:@"快捷操作（不需要目标列表）"];
    [_stack addArrangedSubview:[self actionButton:@"复活当前准星 / HUD 目标" action:@"revive" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"偷取当前瞄准恐龙" action:@"stealaimeddino" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"秒拆当前瞄准建筑" action:@"destroyaimedstructure" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"拾取当前瞄准建筑" action:@"pickupaimedstructure" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"解锁全部图鉴 / 笔记" action:@"unlocknotes" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"取消敌方多人座骑" action:@"unclaimenemymultiseat" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"一键 PVE" action:@"oneclickpve" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"丢弃物品" action:@"dropitems" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"请求物品" action:@"requestitems" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"吹哨攻击" action:@"whistleaggro" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"前往白色平台" action:@"gowhiteplatform" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"挂载最近弩炮" action:@"mountclosestballista" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"重新登录" action:@"relog" mode:@"none"]];
    [_stack addArrangedSubview:[self actionButton:@"测试：自杀" action:@"suicide" mode:@"raw"]];
}

-(void)refreshTapped { [self refreshTargets]; }

-(void)targetTapped:(UIButton *)b {
    NSInteger i = b.tag;
    if (i < 0 || i >= (NSInteger)g_uiTargets.size()) return;
    g_uiSelectedActor = g_uiTargets[(size_t)i].actor;
    g_uiSelectedKind = g_uiTargets[(size_t)i].kind;
    g_uiLastMessage = [NSString stringWithFormat:@"已选中 %s", g_uiTargets[(size_t)i].display.c_str()];
    [self rebuild];
}

-(void)actionTapped:(Ark2ActionButton *)b {
    NSString *action = b.actionName;
    NSString *mode = b.argMode;
    NSString *arg = @"";
    if ([mode isEqualToString:@"dino"] || [mode isEqualToString:@"structure"] || [mode isEqualToString:@"player"]) {
        if (!g_uiSelectedActor) { g_uiLastMessage = @"请先刷新目标并点选一行"; [self rebuild]; return; }
        if (g_uiSelectedKind != [mode UTF8String]) {
            g_uiLastMessage = [NSString stringWithFormat:@"当前目标是 %s，不是 %@", g_uiSelectedKind.c_str(), mode];
            [self rebuild]; return;
        }
        arg = [NSString stringWithFormat:@"0x%llx", (unsigned long long)g_uiSelectedActor];
    }
    NSString *res = nil;
    @try {
        if ([action isEqualToString:@"suicide"]) res = [_api suicide];
        else res = [_api ops:action arg:arg];
    } @catch (NSException *ex) {
        res = [NSString stringWithFormat:@"EXCEPTION: %@", ex.reason];
    }
    g_uiLastMessage = [NSString stringWithFormat:@"%@ → %@", b.currentTitle, res ?: @"nil"];
    [self rebuild];
}

@end

static void ark_ui_install_main(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[Ark2NativeUI shared] install];
    });
}

__attribute__((constructor))
static void Ark2NativeNativeUIEntry(void) {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            ark_ui_install_main();
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            ark_ui_install_main();
        });
    }
}

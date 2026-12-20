// H5GG native plugin for the working ARK2 "免卡密/界面优化" dylib.
// Load with:
//   var Ark2Native = h5gg.loadPlugin("Ark2Native", "ark2native.dylib");
//
// All offsets are relative to the loaded dylib base (ASLR safe).
// The plugin calls FunctionCall methods that already exist in the dylib;
// it does not contain any game code or offsets of the game itself.

#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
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

static NSString *exec_console(uintptr_t base, NSString *command) {
    if (!command || command.length == 0) return @"ERROR: empty command";
    if (!check_entry(base, kOffExecuteConsole, 0xd101c3ff)) {
        return @"ERROR: dylib version mismatch (ExecuteConsoleCommand)";
    }
    typedef void (*ExecFn)(void *, std::string);
    ExecFn fn = (ExecFn)(base + kOffExecuteConsole);
    fn(function_call_instance(base), std::string([command UTF8String]));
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
}

static void call_instance_ptr(uintptr_t base, uintptr_t off, uint64_t p) {
    typedef void (*Fn)(void *, void *);
    ((Fn)(base + off))(function_call_instance(base), (void *)(uintptr_t)p);
}

static void call_instance_u64(uintptr_t base, uintptr_t off, uint64_t v) {
    typedef void (*Fn)(void *, uint64_t);
    ((Fn)(base + off))(function_call_instance(base), v);
}

static void call_instance_int(uintptr_t base, uintptr_t off, int v) {
    typedef void (*Fn)(void *, int);
    ((Fn)(base + off))(function_call_instance(base), v);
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

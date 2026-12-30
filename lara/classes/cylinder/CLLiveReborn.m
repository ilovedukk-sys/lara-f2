//
//  CLLiveReborn.m
//  lara-f2 — Cylinder Reborn live engine (port from jaycetheog081-ux/L1ght,
//  RemoteCall/L1ghtLiveTweaks.m). Rewired from L1ght's RemoteCall wrappers to
//  lara's CHRemote (ch_r_*) + CHViewWalk helpers; the Swift live loop owns the
//  timer, session binding and operation gate (see CylinderRebornView.swift).
//
//  Cylinder effects: Cylinder (rweichler) + Cylinder-Reborn (ryannair05), MIT.
//

#import "CLLiveReborn.h"

// CHRemote.h #defines r_class -> ch_r_class, r_msg2_main -> ch_r_msg2_main,
// remote_call_current_pid -> ch_remote_call_current_pid, etc. so the ported
// r_* call sites below resolve onto the Cyanide-home session helpers.
#import "../cyanide_home/CHRemote.h"
#import "../cyanide_home/CHViewWalk.h"

#import <Foundation/Foundation.h>
#import <math.h>
#import <stdio.h>
#import <string.h>

// L1ght's sb_walk entry points map 1:1 onto CHViewWalk.
#define sb_collect_views_main           ch_collect_views_main
#define sb_collect_views_in_windows_main ch_collect_views_in_windows_main

typedef struct { double x, y, w, h; } LiveRect;   // CGRect
typedef struct { double x, y; } LivePoint;         // CGPoint
typedef struct { double m[16]; } LiveTransform3D;  // CATransform3D on 64-bit

#pragma mark - Shared SpringBoard lookups (ported from L1ght)

static uint64_t live_safe_msg(uint64_t obj, const char *selName,
                              uint64_t a0, uint64_t a1, uint64_t a2, uint64_t a3) {
    if (!r_is_objc_ptr(obj) || !selName) return 0;
    if (!r_responds_main(obj, selName)) return 0;
    return r_msg2_main(obj, selName, a0, a1, a2, a3);
}

static uint64_t live_icon_controller(void) {
    uint64_t cls = r_class("SBIconController");
    if (!r_is_objc_ptr(cls)) return 0;
    return r_msg2(cls, "sharedInstance", 0, 0, 0, 0);
}

static uint64_t live_icon_manager(uint64_t ctrl) {
    return live_safe_msg(ctrl, "iconManager", 0, 0, 0, 0);
}

static uint64_t live_root_folder_controller(uint64_t ctrl, uint64_t mgr) {
    uint64_t roots[] = { mgr, ctrl };
    const char *sels[] = { "rootFolderController", "_rootFolderController",
                           "rootFolderViewController", NULL };
    for (int i = 0; i < 2; i++) {
        if (!r_is_objc_ptr(roots[i])) continue;
        for (int s = 0; sels[s]; s++) {
            uint64_t fc = live_safe_msg(roots[i], sels[s], 0, 0, 0, 0);
            if (r_is_objc_ptr(fc)) return fc;
        }
    }
    return 0;
}

static uint64_t live_dock_list_view(uint64_t ctrl, uint64_t mgr, uint64_t rootFC) {
    uint64_t dock = live_safe_msg(mgr, "dockListView", 0, 0, 0, 0);
    if (!r_is_objc_ptr(dock)) dock = live_safe_msg(ctrl, "dockListView", 0, 0, 0, 0);
    if (!r_is_objc_ptr(dock)) dock = live_safe_msg(rootFC, "dockListView", 0, 0, 0, 0);
    return dock;
}

static void cyl_identity(LiveTransform3D *t) {
    memset(t, 0, sizeof(*t));
    t->m[0] = t->m[5] = t->m[10] = t->m[15] = 1.0;
}

#pragma mark - Cylinder Reborn state

static int      gCylStyle;
static uint64_t gCylScrollView;
static uint64_t gCylPages[32];
static uint64_t gCylLayers[32];
static int      gCylPageCount;
static double   gCylPageWidth;
static int      gCylPid;
static int      gCylTicks;
static double   gCylLastOffsetX;
static bool     gCylHaveOffset;

static void cyl_apply_transform(uint64_t layer, const LiveTransform3D *t, double opacity) {
    if (!r_is_objc_ptr(layer)) return;
    r_msg2_main_raw(layer, "setTransform:", t, sizeof(*t),
                    NULL, 0, NULL, 0, NULL, 0);
    float op = (float)opacity;
    r_msg2_main_raw(layer, "setOpacity:", &op, sizeof(op),
                    NULL, 0, NULL, 0, NULL, 0);
}

static void cyl_restore_layers(void) {
    LiveTransform3D ident;
    cyl_identity(&ident);
    for (int i = 0; i < gCylPageCount && i < 32; i++) {
        cyl_apply_transform(gCylLayers[i], &ident, 1.0);
    }
}

static void cyl_clear_cache(void) {
    gCylScrollView = 0;
    gCylPageCount = 0;
    gCylPageWidth = 0;
    gCylPid = 0;
    gCylTicks = 0;
    gCylLastOffsetX = 0;
    gCylHaveOffset = false;
    memset(gCylPages, 0, sizeof(gCylPages));
    memset(gCylLayers, 0, sizeof(gCylLayers));
}

static bool cyl_resolve(void) {
    cyl_clear_cache();
    uint64_t ctrl = live_icon_controller();
    if (!r_is_objc_ptr(ctrl)) return false;
    uint64_t mgr = live_icon_manager(ctrl);
    uint64_t rootFC = live_root_folder_controller(ctrl, mgr);
    if (!r_is_objc_ptr(rootFC)) return false;
    uint64_t rootView = live_safe_msg(rootFC, "rootFolderView", 0, 0, 0, 0);
    if (!r_is_objc_ptr(rootView)) rootView = live_safe_msg(rootFC, "folderView", 0, 0, 0, 0);
    if (!r_is_objc_ptr(rootView)) rootView = live_safe_msg(rootFC, "view", 0, 0, 0, 0);
    if (!r_is_objc_ptr(rootView)) return false;

    uint64_t clsListView = r_class("SBIconListView");
    uint64_t dockLV = live_dock_list_view(ctrl, mgr, rootFC);
    uint64_t rawPages[40] = {0};
    int rawCount = 0;
    uint64_t lists = r_msg2_main_retained(rootView, "iconListViews");
    if (r_is_objc_ptr(lists)) {
        rawCount = r_array_items_of_class(lists, clsListView, rawPages, 40);
        r_release(lists);
    }
    if (rawCount <= 0) {
        rawCount = sb_collect_views_main(rootView, clsListView, rawPages, 40);
    }
    if (rawCount <= 0) {
        rawCount = sb_collect_views_in_windows_main(clsListView, rawPages, 40);
    }
    int n = 0;
    for (int i = 0; i < rawCount && n < 32; i++) {
        uint64_t page = rawPages[i];
        if (!r_is_objc_ptr(page)) continue;
        if (r_is_objc_ptr(dockLV) && page == dockLV) continue;
        uint64_t layer = r_msg2_main(page, "layer", 0, 0, 0, 0);
        if (!r_is_objc_ptr(layer)) continue;
        gCylPages[n] = page;
        gCylLayers[n] = layer;
        n++;
    }
    if (n <= 0) return false;

    uint64_t scroll = 0;
    const char *scrollSels[] = { "scrollView", "_scrollView", "iconScrollView", "contentScrollView", NULL };
    for (int s = 0; scrollSels[s] && !r_is_objc_ptr(scroll); s++) {
        scroll = live_safe_msg(rootView, scrollSels[s], 0, 0, 0, 0);
    }
    if (!r_is_objc_ptr(scroll)) {
        uint64_t clsScroll = r_class("UIScrollView");
        uint64_t scrolls[8] = {0};
        int sc = sb_collect_views_main(rootView, clsScroll, scrolls, 8);
        if (sc <= 0) sc = sb_collect_views_in_windows_main(clsScroll, scrolls, 8);
        for (int i = 0; i < sc; i++) {
            LiveRect b = {0};
            if (!r_is_objc_ptr(scrolls[i])) continue;
            if (!r_msg2_main_struct_ret(scrolls[i], "bounds", &b, sizeof(b),
                                        NULL, 0, NULL, 0, NULL, 0, NULL, 0)) continue;
            if (b.w >= 120.0 && b.h >= 120.0) {
                scroll = scrolls[i];
                break;
            }
        }
    }
    if (!r_is_objc_ptr(scroll)) return false;

    LiveRect pb = {0};
    double width = 0;
    if (r_msg2_main_struct_ret(gCylPages[0], "bounds", &pb, sizeof(pb),
                               NULL, 0, NULL, 0, NULL, 0, NULL, 0)) {
        width = pb.w;
    }
    if (!(width > 0)) {
        LiveRect sb = {0};
        if (r_msg2_main_struct_ret(scroll, "bounds", &sb, sizeof(sb),
                                   NULL, 0, NULL, 0, NULL, 0, NULL, 0)) {
            width = sb.w;
        }
    }
    if (!(width > 0)) return false;

    gCylScrollView = scroll;
    gCylPageCount = n;
    gCylPageWidth = width;
    gCylPid = remote_call_current_pid();
    printf("[CYLINDER-REBORN] pages=%d width=%.1f scroll=0x%llx\n", n, width,
           (unsigned long long)scroll);
    return true;
}

bool cl_reborn_begin(int style) {
    if (style < 0 || style > 4) style = 0;
    gCylStyle = style;
    return cyl_resolve();
}

void cl_reborn_set_style(int style) {
    if (style < 0 || style > 4) return;
    gCylStyle = style;
}

int cl_reborn_page_count(void) { return gCylPageCount; }

bool cl_reborn_tick(void) {
    int style = gCylStyle;
    int pid = remote_call_current_pid();
    if (pid != gCylPid || gCylPageCount <= 0 || !r_is_objc_ptr(gCylScrollView)) {
        if (!cyl_resolve()) return true;
    }
    gCylTicks++;
    if (gCylTicks > 1 && (gCylTicks % 240) == 0) {
        // Periodically drop cached views so SpringBoard layout changes
        // (rotation, respring, icon move) are picked up. Restore first.
        cyl_restore_layers();
        if (!cyl_resolve()) return true;
    }

    LivePoint offset = {0, 0};
    if (!r_msg2_main_struct_ret(gCylScrollView, "contentOffset", &offset, sizeof(offset),
                                NULL, 0, NULL, 0, NULL, 0, NULL, 0)) {
        cyl_clear_cache();
        return false;
    }
    if (gCylHaveOffset && fabs(offset.x - gCylLastOffsetX) < 0.01) return true;
    gCylHaveOffset = true;
    gCylLastOffsetX = offset.x;

    const double width = gCylPageWidth;
    for (int i = 0; i < gCylPageCount && i < 32; i++) {
        double p = (offset.x - (double)i * width) / width;
        if (p > 1.5) p = 1.5;
        if (p < -1.5) p = -1.5;
        double ap = fabs(p);
        LiveTransform3D t;
        cyl_identity(&t);
        double opacity = 1.0;

        if (style == 0) { // Cube
            if (ap > 1.02) {
                opacity = 0.0;
            } else {
                double angle = p * (M_PI_2);
                double c = cos(angle), s = sin(angle);
                t.m[0] = c;
                t.m[2] = -s;
                t.m[8] = s;
                t.m[10] = c;
                t.m[11] = -1.0 / 900.0;
                t.m[12] = p * width * 0.5;
            }
        } else if (style == 1) { // Page Turn
            if (ap > 1.08) {
                opacity = 0.0;
            } else {
                double angle = p * 1.30;
                double c = cos(angle), s = sin(angle);
                t.m[0] = c;
                t.m[2] = -s;
                t.m[8] = s;
                t.m[10] = c;
                t.m[11] = -1.0 / 1100.0;
                t.m[12] = p * width * 0.28;
                opacity = 1.0 - 0.30 * ap;
            }
        } else if (style == 2) { // Fade
            if (ap > 1.05) {
                opacity = 0.0;
            } else {
                double scale = 1.0 - 0.06 * ap;
                t.m[0] = scale;
                t.m[5] = scale;
                t.m[12] = p * width * 0.05;
                opacity = 1.0 - 0.85 * ap;
            }
        } else if (style == 3) { // Zoom
            if (ap > 1.05) {
                opacity = 0.0;
            } else {
                double scale = 1.0 - 0.18 * ap;
                t.m[0] = scale;
                t.m[5] = scale;
                t.m[12] = p * width * 0.18;
                opacity = 1.0 - 0.55 * ap;
            }
        } else { // Wave
            if (ap > 1.08) {
                opacity = 0.0;
            } else {
                double a = p * 0.22;
                double c = cos(a), s = sin(a);
                double scaleY = 1.0 - 0.08 * ap;
                t.m[0] = c;
                t.m[1] = s;
                t.m[4] = -s;
                t.m[5] = c * scaleY;
                t.m[11] = -1.0 / 1000.0;
                t.m[12] = p * width * 0.10;
                opacity = 1.0 - 0.25 * ap;
            }
        }
        if (opacity < 0.0) opacity = 0.0;
        cyl_apply_transform(gCylLayers[i], &t, opacity);
    }
    return true;
}

void cl_reborn_restore(void) {
    if (remote_call_current_pid() > 0 && gCylPageCount > 0) {
        cyl_restore_layers();
    }
}

void cl_reborn_reset(void) {
    cyl_clear_cache();
}

#pragma mark - Dock 3D state

static double   gDock3DIntensity;
static uint64_t gDock3DLayer;
static int      gDock3DPid;
static int      gDock3DTicks;

static bool dock3d_resolve(void) {
    gDock3DLayer = 0;
    gDock3DPid = remote_call_current_pid();
    uint64_t ctrl = live_icon_controller();
    if (!r_is_objc_ptr(ctrl)) return false;
    uint64_t mgr = live_icon_manager(ctrl);
    uint64_t rootFC = live_root_folder_controller(ctrl, mgr);
    uint64_t dock = live_dock_list_view(ctrl, mgr, rootFC);
    if (!r_is_objc_ptr(dock)) return false;
    uint64_t layer = r_msg2_main(dock, "layer", 0, 0, 0, 0);
    if (!r_is_objc_ptr(layer)) return false;
    gDock3DLayer = layer;
    return true;
}

bool cl_dock3d_begin(double intensity) {
    if (intensity < 0.2) intensity = 0.2;
    if (intensity > 1.0) intensity = 1.0;
    gDock3DIntensity = intensity;
    gDock3DTicks = 0;
    return dock3d_resolve();
}

void cl_dock3d_set_intensity(double intensity) {
    if (intensity < 0.2) intensity = 0.2;
    if (intensity > 1.0) intensity = 1.0;
    gDock3DIntensity = intensity;
}

bool cl_dock3d_tick(void) {
    int pid = remote_call_current_pid();
    if (pid != gDock3DPid || !r_is_objc_ptr(gDock3DLayer)) {
        if (!dock3d_resolve()) return true;
    }
    gDock3DTicks++;
    if (gDock3DTicks > 1 && (gDock3DTicks % 6) == 0) {
        // Re-resolve periodically; SpringBoard rebuilds the dock view on
        // layout changes and drops our transform with the old layer.
        gDock3DLayer = 0;
        if (!dock3d_resolve()) return true;
    }
    if (!r_is_objc_ptr(gDock3DLayer)) return true;
    double intensity = gDock3DIntensity;
    if (intensity < 0.2) intensity = 0.2;
    if (intensity > 1.0) intensity = 1.0;
    double angle = 0.32 * intensity; // ~18 degrees at 1.0
    double c = cos(angle);
    double s = sin(angle);
    double scale = 1.0 - 0.06 * intensity;
    LiveTransform3D t;
    cyl_identity(&t);
    t.m[0] = scale;
    t.m[5] = c * scale;
    t.m[6] = -s * scale;
    t.m[9] = s * scale;
    t.m[10] = c * scale;
    t.m[11] = -1.0 / 800.0;
    t.m[13] = -6.0 * intensity;
    r_msg2_main_raw(gDock3DLayer, "setTransform:", &t, sizeof(t),
                    NULL, 0, NULL, 0, NULL, 0);
    return true;
}

void cl_dock3d_restore(void) {
    if (remote_call_current_pid() > 0 && r_is_objc_ptr(gDock3DLayer)) {
        LiveTransform3D ident;
        cyl_identity(&ident);
        float op = 1.0f;
        r_msg2_main_raw(gDock3DLayer, "setTransform:", &ident, sizeof(ident),
                        NULL, 0, NULL, 0, NULL, 0);
        r_msg2_main_raw(gDock3DLayer, "setOpacity:", &op, sizeof(op),
                        NULL, 0, NULL, 0, NULL, 0);
    }
}

void cl_dock3d_reset(void) {
    gDock3DLayer = 0;
    gDock3DPid = 0;
    gDock3DTicks = 0;
}

//
//  CLLiveReborn.h
//  lara-f2 — Cylinder Reborn live engine (port from jaycetheog081-ux/L1ght)
//
//  App-side per-frame Home Screen page transitions and a perspective Dock,
//  driven over lara's existing SpringBoard RemoteCall session. Unlike the Lua
//  Cylinder port (which needs in-SpringBoard code injection for live frames),
//  this reads the Home Screen scroll view's contentOffset each tick and writes
//  CATransform3D + opacity onto every SBIconListView page layer from the app.
//
//  No exploit, offsets or code injection of its own: it uses the CHRemote
//  helpers (ch_r_*) and CHViewWalk BFS on the session CyanideHomeRuntime binds.
//  The caller MUST run every cl_* entry point on CyanideHomeRuntime's shared
//  serial SpringBoard executor, under ch_remote_begin/end_operation, with the
//  session already bound (ch_remote_set_session). See CylinderRebornView.swift
//  and Dock3DView.swift for the DispatchSource live-loop wiring.
//
//  Original Cylinder effects: Cylinder by Reed Weichler (rweichler) and
//  Cylinder-Reborn by Ryan Nair (ryannair05), MIT. These five transforms are
//  hand-written approximations, not the Lua scripts.
//

#ifndef CLLIVEREBORN_H
#define CLLIVEREBORN_H

#import <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- Cylinder Reborn -------------------------------------------------------
// style: 0 Cube, 1 Page Turn, 2 Fade, 3 Zoom, 4 Wave.

/// Sets the effect and resolves the Home Screen scroll view + page layers in
/// the bound session. Returns true when at least one page layer was found.
bool cl_reborn_begin(int style);

/// Updates the effect for an already-running loop (no re-resolve). Safe to call
/// off the resolve path; the next tick applies the new style.
void cl_reborn_set_style(int style);

/// One frame: re-resolves if SpringBoard changed, reads contentOffset and
/// writes the per-page transform/opacity. Returns false only on a session read
/// failure (the caller's loop then relies on proc.isBroken to stop); returns
/// true otherwise, including when a transient resolve failed (retried next tick).
bool cl_reborn_tick(void);

/// Restores identity transform + full opacity on every cached page layer.
void cl_reborn_restore(void);

/// Drops the cached scroll view / page / layer handles.
void cl_reborn_reset(void);

/// Pages resolved by the last cl_reborn_begin/tick (diagnostics).
int  cl_reborn_page_count(void);

// ---- Dock 3D ---------------------------------------------------------------
// intensity: 0.2 ... 1.0 (clamped).

/// Resolves the Dock list view's layer in the bound session. Returns true on success.
bool cl_dock3d_begin(double intensity);

/// Updates intensity for a running loop; the next tick re-applies.
void cl_dock3d_set_intensity(double intensity);

/// One frame: re-resolves periodically and writes the perspective transform.
bool cl_dock3d_tick(void);

/// Restores identity transform + full opacity on the Dock layer.
void cl_dock3d_restore(void);

/// Drops the cached Dock layer handle.
void cl_dock3d_reset(void);

#ifdef __cplusplus
}
#endif

#endif /* CLLIVEREBORN_H */

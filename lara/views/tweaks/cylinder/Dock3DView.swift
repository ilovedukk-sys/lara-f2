//
//  Dock3DView.swift
//  lara-f2 — Dock 3D live engine (port from jaycetheog081-ux/L1ght)
//
//  Perspective-tilted Dock driven from lara over RemoteCall. A slow
//  DispatchSource loop writes a CATransform3D to the Dock list view's layer
//  and re-applies it periodically so SpringBoard layout passes don't flatten
//  it. Keep lara in the foreground; Stop or a respring restores the flat Dock.
//

import SwiftUI

struct Dock3DView: View {
    @ObservedObject var mgr: laramgr
    @AppStorage("cl_dock3d_intensity") private var intensity: Double = 0.6
    @State private var running = false
    @State private var active = false
    @State private var status = ""
    @State private var loop: DispatchSourceTimer?

    var body: some View {
        List {
            Section(header: HeaderLabel(text: "Dock 3D", icon: "square.3.layers.3d.down.right"),
                    footer: Text("Tilts the Dock back in perspective with depth and a slight lift, applied live over RemoteCall. Keep lara in the foreground; Stop restores the flat Dock, a respring also restores stock.")) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(L("Intensity"))
                        Spacer()
                        Text(String(format: "%.2f", intensity))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $intensity, in: 0.2...1.0, step: 0.05)
                        .onChange(of: intensity) { newValue in
                            if active { cl_dock3d_set_intensity(newValue) }
                        }
                }
            }

            Section(header: HeaderLabel(text: "Actions", icon: "play.circle")) {
                CyanideHomeRunButton(title: active ? "Stop Dock 3D" : "Start Dock 3D",
                                     systemImage: active ? "stop.circle" : "play.circle",
                                     disabled: !mgr.rcready, running: running) {
                    if active { stop() } else { start() }
                }
                HStack {
                    Text(L("State"))
                    Spacer()
                    Text(active ? L("Running") : L("Idle"))
                        .foregroundColor(active ? .green : .secondary)
                }
            }
            CyanideHomeStatusBanner(text: status)
        }
        .navigationTitle("Dock 3D")
        .onAppear { CyanideHomeRuntime.bootstrap() }
        .onDisappear { if active { stop() } }
    }

    private func start() {
        running = true
        status = L("Resolving the Dock…")
        CyanideHomeRuntime.runSpringBoard(mgr, name: "Dock 3D") {
            cl_dock3d_begin(intensity)
        } completion: { ok in
            guard ok else {
                running = false
                active = false
                status = L("Could not find the Dock. Open the Home Screen and try again.")
                return
            }
            let timer = CyanideHomeRuntime.startLiveLoop(
                mgr, name: "Dock 3D", intervalMs: 500,
                tick: { _ in cl_dock3d_tick() },
                onStop: {
                    // Only fires on an involuntary stop (broken/stale session or
                    // background); an explicit Stop cancels the timer first.
                    active = false
                    loop = nil
                    status = L("Dock 3D stopped (session ended or app backgrounded).")
                })
            loop = timer
            running = false
            if timer == nil {
                active = false
                status = L("RemoteCall is not ready for a live loop. Initialize SpringBoard first.")
            } else {
                active = true
                status = L("Dock 3D running.")
            }
        }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
        running = true
        CyanideHomeRuntime.runSpringBoard(mgr, name: "Stop Dock 3D") {
            cl_dock3d_restore()
            cl_dock3d_reset()
            return true
        } completion: { _ in
            running = false
            active = false
            status = L("Dock 3D stopped. Dock restored.")
        }
    }
}

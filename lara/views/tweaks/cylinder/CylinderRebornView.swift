//
//  CylinderRebornView.swift
//  lara-f2 — Cylinder Reborn live engine (port from jaycetheog081-ux/L1ght)
//
//  App-driven per-frame Home Screen page transitions over lara's SpringBoard
//  RemoteCall session. This is the live-animation path the Lua Cylinder port
//  can't do without code injection: a DispatchSource loop reads the Home
//  Screen scroll contentOffset and writes CATransform3D + opacity to each page
//  layer. Keep lara in the foreground; Stop or a respring restores stock.
//

import SwiftUI

struct CylinderRebornView: View {
    @ObservedObject var mgr: laramgr
    @AppStorage("cl_reborn_style") private var style: Int = 0
    @State private var running = false
    @State private var active = false
    @State private var status = ""
    @State private var loop: DispatchSourceTimer?

    private struct Effect: Identifiable {
        let id: Int
        let name: String
        let detail: String
    }

    private let effects: [Effect] = [
        Effect(id: 0, name: "Cube", detail: "Pages fold around a 3D cube as you swipe"),
        Effect(id: 1, name: "Page Turn", detail: "Angled page-turn rotation with depth and fade"),
        Effect(id: 2, name: "Fade", detail: "Cross-fade pages with a subtle scale"),
        Effect(id: 3, name: "Zoom", detail: "Outgoing page shrinks away while the next zooms in"),
        Effect(id: 4, name: "Wave", detail: "Gentle 3D wave and vertical squash between pages"),
    ]

    var body: some View {
        List {
            Section(header: HeaderLabel(text: "Cylinder Reborn", icon: "cube.transparent"),
                    footer: Text("Live 3D Home Screen page transitions driven from lara over RemoteCall — no code injection. Pick an effect, keep lara in the foreground, and swipe between Home Screen pages. Stop restores the pages; a respring also restores stock.")) {
                Picker(L("Effect"), selection: $style) {
                    ForEach(effects) { e in
                        Text(L(e.name)).tag(e.id)
                    }
                }
                .onChange(of: style) { newValue in
                    if active { cl_reborn_set_style(Int32(newValue)) }
                }
                if let e = effects.first(where: { $0.id == style }) {
                    Text(L(e.detail))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section(header: HeaderLabel(text: "Actions", icon: "play.circle")) {
                CyanideHomeRunButton(title: active ? "Stop Cylinder Reborn" : "Start Cylinder Reborn",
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
        .navigationTitle("Cylinder Reborn")
        .onAppear { CyanideHomeRuntime.bootstrap() }
        .onDisappear { if active { stop() } }
    }

    private func start() {
        running = true
        status = L("Resolving the Home Screen pages…")
        CyanideHomeRuntime.runSpringBoard(mgr, name: "Cylinder Reborn") {
            cl_reborn_begin(Int32(style))
        } completion: { ok in
            guard ok else {
                running = false
                active = false
                status = L("Could not find the Home Screen pages. Open the Home Screen and try again.")
                return
            }
            let timer = CyanideHomeRuntime.startLiveLoop(
                mgr, name: "Cylinder Reborn", intervalMs: 50,
                tick: { _ in cl_reborn_tick() },
                onStop: {
                    // Only fires on an involuntary stop (broken/stale session or
                    // background); an explicit Stop cancels the timer first.
                    active = false
                    loop = nil
                    status = L("Cylinder Reborn stopped (session ended or app backgrounded).")
                })
            loop = timer
            running = false
            if timer == nil {
                active = false
                status = L("RemoteCall is not ready for a live loop. Initialize SpringBoard first.")
            } else {
                active = true
                status = L("Cylinder Reborn running. Swipe between Home Screen pages.")
            }
        }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
        running = true
        CyanideHomeRuntime.runSpringBoard(mgr, name: "Stop Cylinder Reborn") {
            cl_reborn_restore()
            cl_reborn_reset()
            return true
        } completion: { _ in
            running = false
            active = false
            status = L("Cylinder Reborn stopped. Pages restored.")
        }
    }
}

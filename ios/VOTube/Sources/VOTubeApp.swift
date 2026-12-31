import SwiftUI
import WebKit
import AVFoundation

@main struct VOTubeApp: App {
    @StateObject private var browser = Browser()
    @State private var settings = false
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
                ShellView(browser: browser) { settings = true }.ignoresSafeArea()
                if let message = browser.banner {
                    Text(message).font(.callout).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .padding(.horizontal).padding(.bottom, 76).allowsHitTesting(false)
                }
                #if targetEnvironment(simulator)
                if !Set(ProcessInfo.processInfo.arguments).isDisjoint(with: ["--open", "--probe"]) { TestProbe(browser: browser, sheet: $settings) }
                #endif
            }
            .background(Color.black.ignoresSafeArea())
            .preferredColorScheme(.dark)
            .sheet(isPresented: $settings) { SettingsView(browser: browser) }
            .onAppear {
                #if targetEnvironment(simulator)
                settings = ProcessInfo.processInfo.arguments.contains("--smoke")
                #endif
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            }
            .onChange(of: phase) { _, state in
                if state == .background { browser.enteredBackground() }
            }
        }
    }
}

#if targetEnvironment(simulator)
/// Lets the UI tests read what the player is doing.
private struct TestProbe: View {
    let browser: Browser
    let sheet: Binding<Bool>
    @State private var status = "loading"
    var body: some View {
        Text(status).font(.system(size: 5)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("probe")
            .task {
                while !Task.isCancelled {
                    let page = try? await browser.player.web.evaluateJavaScript("""
                        (() => { const v = document.querySelector('#movie_player video');
                          const root = document.querySelector('#player-container-id vot-shadow-host')?.shadowRoot;
                          return [v ? (v.paused ? 'paused' : 'playing') : 'novideo', v ? v.currentTime.toFixed(1) : 0,
                            v?.muted ? 'muted' : 'sound', 'vot=' + !!root, 'pip=' + !!document.querySelector('.ytt-pip'),
                            'down=' + !!document.querySelector('.ytt-down'), 'w=' + innerWidth, 'h=' + innerHeight,
                            'translate=' + (root?.querySelector('.vot-segmented-button')?.dataset.status || '-'),
                            location.pathname + location.search,
                            (document.querySelector('ytm-player-error-message-renderer, .ytp-error')?.textContent || '').trim().slice(0, 90)].join(' ') })()
                        """)
                    status = "\(browser.shell?.state.rawValue ?? "none") \(page as? String ?? "-") feed=\(browser.browse.web.url?.path ?? "") button=\(browser.shell?.pillEvents ?? "") sheet=\(sheet.wrappedValue)"
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
    }
}
#endif

private struct SettingsView: View {
    @ObservedObject var browser: Browser
    @Environment(\.dismiss) var dismiss
    @State private var copied = false
    let categories: [(String,String,Color)] = [
        ("sponsor","Спонсор",.green), ("selfpromo","Самореклама",.yellow),
        ("interaction","Подписка и лайки",.purple), ("intro","Вступление",.cyan), ("outro","Завершение",.blue)
    ]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Button { browser.browse.web.goBack(); dismiss() } label: { Label("Назад",systemImage:"chevron.left") }
                            .disabled(!browser.browse.web.canGoBack)
                        Spacer()
                        Button { browser.home(); dismiss() } label: { Label("Главная",systemImage:"house") }
                        Spacer()
                        Button { (browser.shell?.state == .expanded ? browser.player : browser.browse).web.reload(); dismiss() } label: { Label("Обновить",systemImage:"arrow.clockwise") }
                    }.buttonStyle(.borderless).labelStyle(.iconOnly).font(.title3).padding(.vertical, 6)
                }
                Section {
                    Picker("Язык озвучки", selection: browser.setting("responseLanguage", "ru")) {
                        ForEach(["ru", "en", "uk", "de", "fr", "it", "es", "zh", "ja", "ko", "pt"], id: \.self) {
                            Text(Locale(identifier: "ru").localizedString(forLanguageCode: $0)?.capitalized ?? $0).tag($0)
                        }
                    }
                    Toggle("Автоперевод", isOn: browser.setting("autoTranslate", false))
                    Toggle("Умное приглушение", isOn: browser.setting("enabledSmartDucking", true))
                    volume("Перевод", "defaultVolume", 100)
                    volume("Оригинал", "autoVolume", 15)
                } header: { Label("Озвучка", systemImage: "waveform") }
                  footer: { Text("Для текущего видео откройте ⋮ на плеере. Новые значения по умолчанию применяются после перезагрузки страницы. При переводе данные видео передаются сервису Яндекса.") }
                Section {
                    Toggle("Метки SponsorBlock", isOn: browser.setting("votube_sb_enabled", false))
                    if browser.setting("votube_sb_enabled", false).wrappedValue {
                        Toggle("Пропускать отмеченные фрагменты", isOn: browser.setting("votube_sb_auto_skip", false))
                        ForEach(categories, id: \.0) { item in
                            Toggle(isOn: browser.setting("votube_sb_cat_" + item.0, true)) {
                                Label { Text(item.1) } icon: { Circle().fill(item.2).frame(width: 11) }
                            }
                        }
                    }
                    Toggle("Подсветить кнопку «Пропустить»", isOn: browser.setting("votube_highlight_skip", false))
                } header: { Label("Фрагменты и реклама", systemImage: "timeline.selection") }
                  footer: {
                    Text("Метки от [сообщества SponsorBlock](https://sponsor.ajay.app/database) · [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). Сервис получает префикс хеша ID видео. Рекламу YouTube можно пропустить вручную, когда появится кнопка.")
                }
                Section {
                    Toggle("Разрешить фоновый звук", isOn: browser.setting("votube_background", true))
                } footer: { Text("Воспроизведение в фоне и в отдельном окне зависит от YouTube и iOS. Чтобы смотреть поверх других приложений, нажмите значок картинки в картинке в верхнем ряду плеера.") }
                Section {
                    if let update = browser.update {
                        Label("Доступна версия \(update)", systemImage: "arrow.down.circle.fill").foregroundStyle(.tint)
                    }
                    Button(copied ? "Ссылка скопирована" : "Скопировать источник SideStore / AltStore") {
                        UIPasteboard.general.string = Browser.source
                        copied = true
                    }
                    Link("Открыть последний релиз", destination: Browser.releases)
                } header: { Text("Обновления") }
                  footer: { Text("Добавьте источник в SideStore или AltStore Classic. Установкой обновлений и подписью управляет выбранное приложение.\nНа основе VOTube (Kanoel7, MIT) · VOT 1.12.10 (ilyhalight, MIT)") }
            }
            .navigationTitle("VOTube " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
            .toolbar { Button("Готово") { dismiss() } }
        }
        .presentationDragIndicator(.visible)
        .tint(Color(red: 1, green: 0.39, blue: 0.34))
    }

    private func volume(_ title: String, _ key: String, _ fallback: Int) -> some View {
        let value = browser.setting(key, fallback)
        return VStack {
            HStack { Text(title); Spacer(); Text("\(value.wrappedValue)%").monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                   in: 0...100, step: 1).accessibilityLabel(title)
        }
    }
}

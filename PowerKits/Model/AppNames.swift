import Foundation

/// Friendly names and SF Symbols for bundle IDs and processes seen in iOS power logs.
enum AppNames {
    static let known: [String: (name: String, symbol: String)] = [
        "com.apple.mobilesafari": ("Safari", "safari.fill"),
        "com.apple.MobileSMS": ("Messages", "message.fill"),
        "com.apple.mobilemail": ("Mail", "envelope.fill"),
        "com.apple.Maps": ("Maps", "map.fill"),
        "com.apple.camera": ("Camera", "camera.fill"),
        "com.apple.mobileslideshow": ("Photos", "photo.fill"),
        "com.apple.Music": ("Music", "music.note"),
        "com.apple.podcasts": ("Podcasts", "mic.fill"),
        "com.apple.tv": ("TV", "tv.fill"),
        "com.apple.mobilephone": ("Phone", "phone.fill"),
        "com.apple.facetime": ("FaceTime", "video.fill"),
        "com.apple.springboard": ("Home & Lock Screen", "lock.iphone"),
        "com.apple.Preferences": ("Settings", "gearshape.fill"),
        "com.apple.weather": ("Weather", "cloud.sun.fill"),
        "com.apple.mobilenotes": ("Notes", "note.text"),
        "com.apple.mobilecal": ("Calendar", "calendar"),
        "com.apple.reminders": ("Reminders", "checklist"),
        "com.apple.AppStore": ("App Store", "bag.fill"),
        "com.apple.DocumentsApp": ("Files", "folder.fill"),
        "com.apple.Health": ("Health", "heart.fill"),
        "com.apple.Fitness": ("Fitness", "figure.run"),
        "com.apple.shortcuts": ("Shortcuts", "square.on.square"),
        "com.burbn.instagram": ("Instagram", "camera.aperture"),
        "com.google.ios.youtube": ("YouTube", "play.rectangle.fill"),
        "com.spotify.client": ("Spotify", "waveform"),
        "com.tencent.xin": ("WeChat", "message.fill"),
        "net.whatsapp.WhatsApp": ("WhatsApp", "phone.bubble.fill"),
        "com.atebits.Tweetie2": ("X", "xmark"),
        "com.zhiliaoapp.musically": ("TikTok", "music.note.tv"),
        "com.ss.iphone.ugc.Aweme": ("Douyin", "music.note.tv"),
        "com.google.chrome.ios": ("Chrome", "globe"),
        "com.google.Maps": ("Google Maps", "map.fill"),
        "com.netflix.Netflix": ("Netflix", "play.tv.fill"),
        "com.tinyspeck.chatlyio": ("Slack", "number.square.fill"),
        "ph.telegra.Telegraph": ("Telegram", "paperplane.fill"),
        "com.facebook.Facebook": ("Facebook", "person.2.fill"),
        "com.reddit.Reddit": ("Reddit", "bubble.left.and.bubble.right.fill"),
        "com.amazon.Amazon": ("Amazon", "cart.fill"),
        "com.alipay.iphoneclient": ("Alipay", "creditcard.fill"),
        "com.taobao.taobao4iphone": ("Taobao", "cart.fill"),
        "com.sina.weibo": ("Weibo", "bubble.left.fill"),
        "com.xingin.discover": ("Xiaohongshu", "book.fill"),
        "tv.danmaku.bilianime": ("Bilibili", "play.tv.fill"),
        "com.openai.chat": ("ChatGPT", "bubble.left.and.text.bubble.right.fill"),
        "com.anthropic.claude": ("Claude", "sparkles"),
        "com.apple.lock-screen.aod": ("Always-On Display", "moon.stars.fill"),
        "com.apple.lock-screen": ("Lock Screen", "lock.fill"),
        "com.apple.apsd": ("Push Notifications", "bell.badge.fill"),
        "com.apple.findmy": ("Find My", "location.circle.fill"),
        "com.apple.sharingd": ("AirDrop & Sharing", "person.2.wave.2.fill"),
        "com.apple.routined.Routine": ("Location Routines", "location.fill"),
        "com.apple.mediaserverd": ("Media Server", "speaker.wave.2.fill"),
        "com.apple.backboardd": ("Display Server", "rectangle.on.rectangle"),
        "kernel_task": ("Kernel", "cpu.fill"),
        "dasd": ("Background Scheduler", "clock.arrow.2.circlepath"),
        "mDNSResponder": ("Network Discovery", "network"),
        "Unspecified_99": ("Unattributed", "questionmark.circle.fill"),
        "io.tailscale.ipn.ios.network-extension": ("Tailscale", "network.badge.shield.half.filled"),
        "com.baidu.map": ("Baidu Maps", "map.fill"),
        "com.netease.uuremote": ("UU Remote", "display.2"),
        "com.xueqiu": ("Xueqiu", "chart.line.uptrend.xyaxis"),
        "powerkits.other-processes": ("Other processes", "square.stack.3d.down.right.fill"),
        "powerkits.unattributed-hardware": ("Hardware (unattributed)", "cpu"),
        "dev.powerkits.app": ("PowerKits", "bolt.fill"),
    ]

    static func name(for id: String) -> String { known[id]?.name ?? prettyName(from: id) }
    static func symbol(for id: String) -> String { known[id]?.symbol ?? (id.hasPrefix("com.apple.") ? "applelogo" : "app.dashed") }

    /// `com.example.CoolApp` -> `CoolApp`; system processes keep their name.
    static func prettyName(from id: String) -> String {
        guard id.contains(".") else { return id }
        var parts = id.split(separator: ".").map(String.init)
        // Extensions (e.g. `com.foo.Bar.network-extension`) are named after their app.
        let suffixes: Set<String> = ["network-extension", "extension", "widget", "widgets", "intents",
                                     "notification-service", "share", "watchkitapp", "ProxyTunnel", "tunnel"]
        while parts.count > 2, let last = parts.last, suffixes.contains(last) { parts.removeLast() }
        let last = parts.last ?? id
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

import AppKit

/// What a plugin key shows, after applying runtime overrides on top of the manifest.
struct PluginKeyAppearance {
    enum Overlay: Equatable { case ok, alert }

    var image: CGImage?
    var title: String?
    var titleAlignment: String = "bottom"
    var overlay: Overlay?
}

/// Runtime `setTitle` / `setImage` / `showOk` / `showAlert` state per action context. Kept in memory only.
final class PluginAppearanceStore {
    struct Override {
        var title: String?
        var titles: [Int: String] = [:]
        var image: CGImage?
        var images: [Int: CGImage] = [:]
    }

    /// Size SVGs are rasterized at (plugins design for 72 or 144 px keys).
    static let svgSize = 144

    private(set) var overrides: [String: Override] = [:]
    private var overlays: [String: (PluginKeyAppearance.Overlay, Date)] = [:]
    private var manifestImages: [URL: CGImage] = [:]
    private var pendingManifestSVG: Set<URL> = []
    private var imageGeneration: [String: Int] = [:]
    private let rasterizeSVG: (String, Int, @escaping (CGImage?) -> Void) -> Void
    /// Called (on main) whenever something visible changed.
    var onChange: (() -> Void)?

    init(rasterizeSVG: @escaping (String, Int, @escaping (CGImage?) -> Void) -> Void = { SVGRasterizer.shared.render($0, size: $1, completion: $2) }) {
        self.rasterizeSVG = rasterizeSVG
    }

    // MARK: - Updates

    /// `title == nil` resets to the default; `state == nil` applies to every state.
    func setTitle(_ title: String?, state: Int?, context: String) {
        var o = overrides[context] ?? Override()
        if let s = state { o.titles[s] = title } else { o.title = title; o.titles.removeAll() }
        overrides[context] = o
        onChange?()
    }

    /// `image == nil` resets to the manifest image; `state == nil` applies to every state.
    func setImage(_ image: CGImage?, state: Int?, context: String) {
        bumpGeneration(context, state)
        apply(image, state: state, context: context)
    }

    /// Accepts any `setImage` payload string; SVGs are rasterized asynchronously, in order.
    func setImage(string: String?, folder: URL?, state: Int?, context: String) {
        guard let string = string, !string.isEmpty else { return setImage(nil, state: state, context: context) }
        switch PluginImageDecoder.decode(string, folder: folder) {
        case .bitmap(let img): setImage(img, state: state, context: context)
        case .none: setImage(nil, state: state, context: context)
        case .svg(let markup):
            let gen = bumpGeneration(context, state)
            rasterizeSVG(markup, Self.svgSize) { [weak self] img in
                guard let self = self, self.imageGeneration[self.genKey(context, state)] == gen, let img = img else { return }
                self.apply(img, state: state, context: context)
            }
        }
    }

    private func genKey(_ context: String, _ state: Int?) -> String { "\(context)#\(state.map(String.init) ?? "*")" }

    @discardableResult
    private func bumpGeneration(_ context: String, _ state: Int?) -> Int {
        let k = genKey(context, state)
        let g = (imageGeneration[k] ?? 0) + 1
        imageGeneration[k] = g
        if state == nil {
            // An all-states image supersedes pending per-state SVGs too.
            for key in imageGeneration.keys where key.hasPrefix(context + "#") && key != k { imageGeneration[key]! += 1 }
        }
        return g
    }

    private func apply(_ image: CGImage?, state: Int?, context: String) {
        var o = overrides[context] ?? Override()
        if let s = state { o.images[s] = image } else { o.image = image; o.images.removeAll() }
        overrides[context] = o
        onChange?()
    }

    func showOverlay(_ overlay: PluginKeyAppearance.Overlay, context: String, duration: TimeInterval = 1.5, now: Date = Date()) {
        overlays[context] = (overlay, now.addingTimeInterval(duration))
        onChange?()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { [weak self] in
            guard let self = self, let o = self.overlays[context], o.1 <= Date() else { return }
            self.overlays[context] = nil
            self.onChange?()
        }
    }

    /// Forgets everything about contexts that no longer exist.
    func retain(contexts: Set<String>) {
        overrides = overrides.filter { contexts.contains($0.key) }
        overlays = overlays.filter { contexts.contains($0.key) }
        imageGeneration = imageGeneration.filter { k, _ in contexts.contains(String(k.split(separator: "#").first ?? "")) }
    }

    func clear(context: String) {
        overrides[context] = nil
        overlays[context] = nil
        onChange?()
    }

    // MARK: - Resolution

    /// Image: last setImage for the state, else for all states, else the manifest state image.
    /// Title: the user's title, else last setTitle (state, then all), else the manifest state title.
    func resolve(ref: PluginActionRef, manifest: PluginManifest?, userTitle: String, now: Date = Date()) -> PluginKeyAppearance? {
        guard let manifest = manifest, let action = manifest.action(uuid: ref.actionUUID) else { return nil }
        let state = action.states.isEmpty ? max(ref.state, 0) : min(max(ref.state, 0), action.states.count - 1)
        let mState = manifest.state(state, of: action)
        let o = overrides[ref.context]
        var out = PluginKeyAppearance()
        out.image = o?.images[state] ?? o?.image ?? manifestImage(manifest, mState?.image ?? action.icon)
        if !userTitle.isEmpty {
            out.title = userTitle
        } else if let t = o?.titles[state] ?? o?.title {
            out.title = t
        } else if let st = mState, st.showTitle {
            out.title = st.title
        }
        if out.title?.isEmpty == true { out.title = nil }
        out.titleAlignment = mState?.titleAlignment ?? "bottom"
        if let ov = overlays[ref.context], ov.1 > now { out.overlay = ov.0 }
        return out
    }

    private func manifestImage(_ manifest: PluginManifest, _ path: String?) -> CGImage? {
        guard let url = manifest.imageURL(path) else { return nil }
        if let hit = manifestImages[url] { return hit }
        switch PluginImageDecoder.decodeFile(url) {
        case .bitmap(let img):
            manifestImages[url] = img
            return img
        case .svg(let markup):
            guard !pendingManifestSVG.contains(url) else { return nil }
            pendingManifestSVG.insert(url)
            rasterizeSVG(markup, Self.svgSize) { [weak self] img in
                guard let self = self else { return }
                self.pendingManifestSVG.remove(url)
                if let img = img { self.manifestImages[url] = img; self.onChange?() }
            }
            return manifestImages[url]
        case .none:
            return nil
        }
    }

    func invalidateManifestImages() { manifestImages.removeAll() }
}

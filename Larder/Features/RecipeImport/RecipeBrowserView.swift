import SwiftUI
import WebKit

/// BBC Good Food inside Larder (Tommy, 21/12). Tommy browses and signs in on BBC's own pages; Larder
/// never reads, fills or stores anything there. "Add to Larder" reads the one recipe page that's open,
/// only when tapped, and only on a Good Food recipe page. The sign-in is kept by the web view's own
/// cookie store, so it's remembered next time.
struct RecipeBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = RecipeBrowserPage()
    @State private var reading = false
    @State private var problem: String?
    @State private var imported: Recipe?

    var service: any RecipeImportService = ClaudeFixtures.enabled("-LarderPhotoFixture")
        ? FixtureRecipeImportService() : ClaudeRecipeImportService()

    var body: some View {
        NavigationStack {
            RecipeWebView(page: page)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if page.loading { ProgressView(value: page.progress).tint(.hero) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .navigationTitle(RecipeImport.siteName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { page.webView.goBack() } label: { Label("Back", systemImage: "chevron.backward") }
                            .disabled(!page.canGoBack)
                        Button { page.webView.reload() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    }
                }
                .sheet(item: $imported) { recipe in
                    RecipeImportReview(recipe: recipe) { dismiss() }
                }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            if let problem {
                Text(problem)
                    .font(.dm(.footnote))
                    .foregroundStyle(.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { Task { await addToLarder() } } label: {
                HStack(spacing: 8) {
                    if reading { ProgressView().tint(.onaccent) }
                    Text(reading ? "Reading the recipe…" : "Add to Larder")
                }
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.styleCFilled)
            .disabled(!RecipeImport.canImport(page.url) || reading || page.loading)
            .accessibilityHint(RecipeImport.canImport(page.url)
                               ? "Reads this recipe's ingredients for you to check"
                               : "Open a recipe first")
            if !RecipeImport.canImport(page.url) {
                Text("Open a recipe, then add it. Sign in on BBC's own page if you want your saved recipes.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.bg)
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: StyleC.border) }
    }

    private func addToLarder() async {
        guard RecipeImport.canImport(page.url) else { return }
        reading = true
        problem = nil
        defer { reading = false }
        guard let snapshot = await page.read() else {
            problem = "Couldn't read this page. Wait for it to finish loading, then try again."
            return
        }
        do {
            imported = try await service.recipe(from: snapshot)
            Feedback.play(.success)
        } catch {
            problem = error.message
        }
    }
}

/// The web view and what it's showing.
@MainActor @Observable
final class RecipeBrowserPage: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var url: URL?
    var loading = false
    var progress = 0.0
    var canGoBack = false
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    override init() {
        let configuration = WKWebViewConfiguration()
        // The default store keeps the BBC sign-in between visits.
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        observations = [
            webView.observe(\.estimatedProgress) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.progress = view.estimatedProgress }
            },
            webView.observe(\.url) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.sync(view) }
            },
            webView.observe(\.isLoading) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.sync(view) }
            },
        ]
        webView.load(URLRequest(url: RecipeImport.site))
    }

    private func sync(_ view: WKWebView) {
        url = view.url
        loading = view.isLoading
        canGoBack = view.canGoBack
    }

    /// Only https pages open in here; anything else (mail links, app links) is left alone.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.request.url?.scheme == "https" ? .allow : .cancel
    }

    /// The open page's recipe block and main text. Only called from Add to Larder, on a recipe page.
    func read() async -> RecipeImport.Page? {
        guard let url = webView.url, RecipeImport.canImport(url) else { return nil }
        let script = """
        return {
          title: document.title || "",
          jsonLD: Array.from(document.querySelectorAll('script[type="application/ld+json"]')).map(s => s.textContent || ""),
          text: ((document.querySelector('main') || document.body || {}).innerText || "").slice(0, 20000)
        };
        """
        guard let result = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? [String: Any] else {
            return nil
        }
        return RecipeImport.Page(url: url,
                                 title: result["title"] as? String ?? "",
                                 jsonLD: result["jsonLD"] as? [String] ?? [],
                                 text: result["text"] as? String ?? "")
    }
}

private struct RecipeWebView: UIViewRepresentable {
    let page: RecipeBrowserPage
    func makeUIView(context: Context) -> WKWebView { page.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

#Preview("Light") {
    RecipeBrowserView(service: FixtureRecipeImportService())
        .environment(HouseholdStore.preview())
}

#Preview("Dark") {
    RecipeBrowserView(service: FixtureRecipeImportService())
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.dark)
}

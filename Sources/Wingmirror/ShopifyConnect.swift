import AppKit
import SwiftUI
import WingmirrorShopify

/// What the menu says about Shopify.
enum ShopifyWords {
    static let group = "Shopify"
    static let connect = "Connect a Store…"
    static let checkNow = "Check Now"
    static let none = "No Store Connected"
    static let devDashboard = URL(string: "https://dev.shopify.com/dashboard/")!

    /// A store's line: its name and how it stands. A line that says how something stands has
    /// no action, so it is short enough to read greyed.
    static func line(name: String, problem: ShopifyProblem?) -> String {
        "\(name): \(problem.map(standing) ?? "Connected")"
    }

    static func disconnect(_ name: String) -> String { "Disconnect \(name)…" }

    static func standing(_ problem: ShopifyProblem) -> String {
        switch problem {
        case .refusedToken: return "Token Refused, Connect Again"
        case .refusedApp: return "Client ID or Secret Refused, Connect Again"
        case .notPermitted: return "Not in the App's Organisation"
        case .missingScope: return "Token Needs the \(ShopifyQuery.scope) Scope"
        case .frozen: return "Store Frozen"
        case .noStore: return "No Store at This Address"
        case .paused: return "Connected, Paused by Shopify"
        case .unreachable: return "Shopify Cannot Be Reached"
        case .shopifyFault: return "Shopify Has a Fault"
        case .unreadable: return "Shopify's Answer Was Not Understood"
        case .noSecret: return "Nothing Kept to Sign In With, Connect Again"
        }
    }

    /// Money as the Mac's owner reads it, in the store's currency.
    static func money(_ amount: Decimal, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "en_GB")
        formatter.currencyCode = currency.isEmpty ? "USD" : currency
        return formatter.string(from: amount as NSDecimalNumber) ?? "\(amount)"
    }
}

extension Confirmation {
    static func disconnectShopify(name: String, domain: String) -> Confirmation {
        Confirmation(title: "Disconnect \(name)?",
                     detail: "Its figures leave the panel, and what Wingmirror kept to sign in to \(domain) is taken out of this Mac's Keychain. Nothing in the store changes. The token, or the app it came from, stays as it is in Shopify until you withdraw it there.",
                     proceed: "Disconnect")
    }
}

/// The two things a store can be signed in to with, as the window offers them.
enum ShopifySignIn: String, CaseIterable {
    case token, client

    var choice: String {
        switch self {
        case .token: return "I have an Admin API access token"
        case .client: return "I have a Dev Dashboard app's client ID and secret"
        }
    }

    var how: String {
        switch self {
        case .token: return "Use a token from an app installed on this store."
        case .client: return "Install the app on a store in the same Shopify organisation. Wingmirror renews its token daily."
        }
    }
}

/// What the connect window works out, apart from the window: what was typed turned into a
/// store's address and something to sign in with, and what a check found put into words.
enum ShopifyConnecting {
    enum State: Equatable {
        case editing
        case checking
        case checked(ShopifyChecked)
        case failed(String)
    }

    static let badStore = "Enter the name before .myshopify.com or paste a Shopify admin link."
    static let noToken = "Paste the Admin API access token."
    static let noClient = "Enter both the client ID and the client secret."
    static let notKept = "Couldn’t save the credentials in Keychain."

    static func entry(store: String, kind: ShopifySignIn, token: String, id: String, secret: String) -> Result<(domain: String, credential: ShopifyCredential), ShopifyEntryProblem> {
        guard let domain = ShopifyDomain.reduce(store) else { return .failure(ShopifyEntryProblem(words: badStore)) }
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch kind {
        case .token:
            guard !trimmed(token).isEmpty else { return .failure(ShopifyEntryProblem(words: noToken)) }
            return .success((domain, .accessToken(trimmed(token))))
        case .client:
            guard !trimmed(id).isEmpty, !trimmed(secret).isEmpty else { return .failure(ShopifyEntryProblem(words: noClient)) }
            return .success((domain, .clientCredentials(id: trimmed(id), secret: trimmed(secret))))
        }
    }

    /// The store as Shopify named it, and today's figure: what the owner looks at before Connect.
    static func found(_ checked: ShopifyChecked) -> (store: String, sales: String) {
        ("\(checked.shop.name) · \(checked.shop.domain)",
         checked.salesToday.map { "Sales today so far: \(ShopifyWords.money($0, currency: checked.shop.currency))" } ?? "Shopify has no sales figure for today yet.")
    }

    static func step(_ state: State) -> (detail: String, done: Bool) {
        switch state {
        case .editing: return ("Check the store name and today’s sales before saving your credentials.", false)
        case .checking: return ("Checking the store with Shopify…", false)
        case .checked: return ("Confirm the store", true)
        case .failed(let reason):
            // The menu's recovery instructions would just reopen this window.
            let message: String
            switch reason {
            case ShopifyProblem.refusedToken.reason: message = "Shopify refused this token. Check it or try a new one."
            case ShopifyProblem.refusedApp.reason: message = "Shopify refused these credentials. Check the client ID and secret."
            default: message = reason
            }
            return (message + " Nothing was kept.", false)
        }
    }
}

struct ShopifyEntryProblem: Error, Equatable { var words: String }

final class ShopifyConnectModel: ObservableObject {
    @Published var kind = ShopifySignIn.token { didSet { edited() } }
    @Published var store = "" { didSet { edited() } }
    @Published var token = "" { didSet { edited() } }
    @Published var clientID = "" { didSet { edited() } }
    @Published var secret = "" { didSet { edited() } }
    @Published var state = ShopifyConnecting.State.editing
    /// Where the secret will be kept, in the window's own words.
    @Published var keeping = "Saved in this Mac’s Keychain when you connect.\nSent only to Shopify."

    var check: () -> Void = {}
    var connect: () -> Void = {}
    var cancel: () -> Void = {}
    var openDashboard: () -> Void = {}

    /// What the last check was made with. Connect keeps exactly this, never what is in the
    /// fields at the moment it is clicked.
    var checkedWith: (domain: String, credential: ShopifyCredential)?

    /// What was checked is what gets connected: a change to any field takes the check back,
    /// and one that is still on its way is no longer waited for.
    private func edited() {
        checkedWith = nil
        if state != .editing { state = .editing }
    }

    var entry: Result<(domain: String, credential: ShopifyCredential), ShopifyEntryProblem> {
        ShopifyConnecting.entry(store: store, kind: kind, token: token, id: clientID, secret: secret)
    }
}

struct ShopifyConnectView: View {
    @ObservedObject var model: ShopifyConnectModel
    static let width: CGFloat = 640
    var screenHeight: CGFloat = .infinity

    private enum Field: String {
        case store = "Store"
        case token = "Admin API access token"
        case clientID = "Client ID"
        case secret = "Client secret"
    }

    @FocusState private var focus: Field?
    @FocusState private var signInFocus: ShopifySignIn?
    @Environment(\.colorSchemeContrast) private var contrast

    // Keep the window and its buttons still while credentials and check results change.
    static func height(for visibleHeight: CGFloat) -> CGFloat { min(626, max(300, visibleHeight - 40)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Setup.gap) {
                Image(systemName: "bag").font(.system(size: 29, weight: .medium)).foregroundStyle(Setup.accent)
                    .frame(width: 34, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connect a Shopify store").font(.system(size: 24, weight: .semibold))
                        .tracking(-0.5).foregroundStyle(Setup.fg).accessibilityAddTraits(.isHeader)
                    Text("Show sales on your panel with read-only access to Shopify.")
                        .font(.system(size: 13)).foregroundStyle(Setup.muted)
                }
            }
            .padding(.bottom, 22)

            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        signIn
                        credentials
                        verification.id("verification")
                    }
                    .padding(.trailing, Setup.scroller)
                }
                .padding(.trailing, -Setup.scroller)
                .onChange(of: model.state) { _, state in
                    if state != .editing { reader.scrollTo("verification", anchor: .bottom) }
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "lock").foregroundStyle(Setup.muted).accessibilityHidden(true)
                Text(model.keeping).font(.system(size: 12)).foregroundStyle(Setup.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Cancel", action: model.cancel)
                    .buttonStyle(SetupButtonStyle()).keyboardShortcut(.cancelAction)
                if case .checked = model.state {
                    Button("Connect", action: model.connect)
                        .buttonStyle(SetupButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                } else {
                    Button("Check Connection", action: model.check)
                        .buttonStyle(SetupButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(model.state == .checking)
                }
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 24)
        .padding(.top, 35)
        .padding(.bottom, 22)
        .frame(width: Self.width, height: Self.height(for: screenHeight), alignment: .topLeading)
        .background(Setup.bg)
        .tint(Setup.accent)
        .defaultFocus($focus, .store)
    }

    private var signIn: some View {
        step(1, "Sign-in method") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ShopifySignIn.allCases, id: \.self) { kind in
                    let selected = kind == model.kind
                    Button {
                        if !selected { model.kind = kind }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 15)).foregroundStyle(selected ? Setup.accent : Setup.dim)
                            Text(kind.choice).foregroundStyle(selected ? Setup.fg : Setup.muted)
                        }
                        .frame(height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focused($signInFocus, equals: kind)
                    .onMoveCommand { direction in
                        guard direction == .up || direction == .down else { return }
                        let next: ShopifySignIn = direction == .up ? .token : .client
                        if model.kind != next { model.kind = next }
                        signInFocus = next
                    }
                }
            }
            .accessibilityRepresentation {
                Picker("Sign-in method", selection: $model.kind) {
                    ForEach(ShopifySignIn.allCases, id: \.self) { kind in Text(kind.choice).tag(kind) }
                }
                .pickerStyle(.radioGroup)
            }

            HStack(spacing: 14) {
                Text(model.kind.how).fixedSize(horizontal: false, vertical: true)
                if model.kind == .client {
                    Button("Open Dev Dashboard", action: model.openDashboard)
                        .buttonStyle(SetupButtonStyle())
                }
            }
        }
    }

    private var credentials: some View {
        step(2, "Store details") {
            field(.store) {
                TextField("Store", text: $model.store, prompt: Text("your-store").foregroundColor(Setup.dim))
                    .focused($focus, equals: .store)
                    .accessibilityLabel(Field.store.rawValue)
                    .accessibilityHint("Enter the store name or paste its myshopify.com address or admin link.")
                if !model.store.contains(".") && !model.store.contains("/") {
                    Text(ShopifyDomain.suffix).foregroundStyle(Setup.muted).accessibilityHidden(true)
                }
            }
            if model.kind == .token {
                secure(.token, text: $model.token)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    field(.clientID) {
                        TextField("Client ID", text: $model.clientID, prompt: Text(""))
                            .focused($focus, equals: .clientID)
                            .accessibilityLabel(Field.clientID.rawValue)
                    }
                    .frame(width: 282)
                    secure(.secret, text: $model.secret)
                }
            }
        }
    }

    private var verification: some View {
        let status = ShopifyConnecting.step(model.state)
        return step(3, status.done ? status.detail : "Verify the connection", done: status.done) {
            if case .checked(let checked) = model.state {
                let found = ShopifyConnecting.found(checked)
                VStack(alignment: .leading, spacing: 4) {
                    Text(found.store).font(.system(size: 14, weight: .medium)).foregroundStyle(Setup.fg)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(found.sales).monospacedDigit()
                }
            } else if case .failed = model.state {
                Label(status.detail, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Setup.accent).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    if model.state == .checking { ProgressView().controlSize(.small).accessibilityHidden(true) }
                    Text(status.detail).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, done: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                if done {
                    Circle().fill(Setup.accent)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Setup.bg)
                } else {
                    Circle().strokeBorder(Setup.mark, lineWidth: 1)
                    Text("\(number)").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Setup.muted)
                }
            }
            .frame(width: 22, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Setup.fg)
                        .accessibilityAddTraits(.isHeader)
                    if number == 1 {
                        Spacer()
                        Text("Required scope").font(.system(size: 12))
                        Text(ShopifyQuery.scope).font(.system(size: 12, design: .monospaced)).foregroundStyle(Setup.fg)
                    }
                }
                .frame(minHeight: 22)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13)).foregroundStyle(Setup.muted)
        .padding(14)
        .background(Setup.surface.opacity(0.7), in: shape)
        .overlay(shape.strokeBorder(Setup.line, lineWidth: 1))
    }

    private func field<Content: View>(_ field: Field, @ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let active = focus == field
        return VStack(alignment: .leading, spacing: 5) {
            Text(field.rawValue).font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
            HStack(spacing: 8, content: content)
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced)).foregroundStyle(Setup.fg)
                .padding(.horizontal, 10).frame(height: 34)
                .background(Setup.bg, in: shape)
                .overlay(shape.strokeBorder(active ? Setup.accent : contrast == .increased ? Setup.muted : Setup.mark,
                                            lineWidth: active ? 2 : 1))
                .contentShape(shape)
                .onTapGesture { focus = field }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func secure(_ key: Field, text: Binding<String>) -> some View {
        field(key) {
            SecureField(key.rawValue, text: text, prompt: Text(""))
                .focused($focus, equals: key)
                .accessibilityLabel(key.rawValue)
        }
    }
}

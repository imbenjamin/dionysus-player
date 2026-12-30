import XCTest
@testable import Dionysus

/// `JellyfinAPIClient` is an actor that owns its own `URLSession`, so it
/// can't be swapped for a hand-written fake the way a protocol-backed
/// dependency could. Instead these tests inject a session wired to
/// `MockURLProtocol`, which is the same seam the app itself would use to
/// point at a real server — so what's under test is the real request
/// building, auth header, and decoding logic, not a reimplementation of it.
@MainActor
final class JellyfinAPIClientTests: XCTestCase {
    private let baseURL = URL(string: "https://jellyfin.example.com")!

    override func tearDown() async throws {
        MockURLProtocol.reset()
        // Process-wide singleton, same cross-test-pollution risk
        // `MockURLProtocol.reset()` above already guards against.
        ConnectivityMonitor.shared.reset()
        try await super.tearDown()
    }

    private func makeClient(accessToken: String? = nil) -> JellyfinAPIClient {
        JellyfinAPIClient(baseURL: baseURL, accessToken: accessToken, session: MockURLProtocol.makeSession())
    }

    // MARK: Authentication

    func test_authenticate_postsToExpectedPathAndStoresAccessToken() async throws {
        let client = makeClient()
        let user = UserDto(id: "user-1", name: "ben")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/Users/AuthenticateByName")
            // Not yet signed in, so no token should be on the auth header.
            XCTAssertFalse((request.value(forHTTPHeaderField: "Authorization") ?? "").contains("Token="))

            let body = try JSONDecoder().decode([String: String].self, from: request.capturedHTTPBody ?? Data())
            XCTAssertEqual(body["Username"], "ben")
            XCTAssertEqual(body["Pw"], "hunter2")

            return try MockURLProtocol.encodedJSONResponse(
                for: request,
                value: AuthenticationResult(user: user, accessToken: "new-token", serverId: "server-1")
            )
        }

        let result = try await client.authenticate(username: "ben", password: "hunter2")
        XCTAssertEqual(result.accessToken, "new-token")
        let tokenAfterAuth = await client.accessToken
        XCTAssertEqual(tokenAfterAuth, "new-token")
    }

    func test_authenticate_wrongCredentials_throwsHTTPError() async {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 401, body: Data("Unauthorized".utf8))
        }

        do {
            _ = try await client.authenticate(username: "ben", password: "wrong")
            XCTFail("Expected authentication to throw")
        } catch let JellyfinAPIError.http(status, _) {
            XCTAssertEqual(status, 401)
        } catch {
            XCTFail("Expected JellyfinAPIError.http, got \(error)")
        }
    }

    // MARK: Sign-in screen

    /// Jellyfin's real `/Users/Public` shape, trimmed. `HasPassword` decodes
    /// as given — `true` here even though this account signs in with an empty
    /// password on the demo server, which is why the app doesn't gate on it.
    func test_publicUsers_decodesTheListWithoutAToken() async throws {
        let client = makeClient(accessToken: "previous-session")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, body: Data(#"""
            [{"Name":"demo","ServerId":"s","Id":"u1","PrimaryImageTag":"tag1","HasPassword":true,"HasConfiguredPassword":true},
             {"Name":"Ben","ServerId":"s","Id":"u2","HasPassword":false}]
            """#.utf8))
        }

        let users = try await client.publicUsers()

        XCTAssertEqual(users.map(\.name), ["demo", "Ben"])
        XCTAssertEqual(users.map(\.hasPassword), [true, false])
        XCTAssertEqual(users.first?.primaryImageTag, "tag1")
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.url?.path, "/Users/Public")
        XCTAssertFalse((request.value(forHTTPHeaderField: "Authorization") ?? "").contains("Token="))
    }

    func test_brandingConfiguration_decodesDisclaimerAndSplashscreenSwitch() async throws {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, body: Data(#"""
            {"LoginDisclaimer":"Reset daily.<br/>Enjoy.","CustomCss":"","SplashscreenEnabled":true}
            """#.utf8))
        }

        let branding = try await client.brandingConfiguration()

        XCTAssertEqual(branding.loginDisclaimer, "Reset daily.<br/>Enjoy.")
        XCTAssertEqual(branding.splashscreenEnabled, true)
        XCTAssertEqual(MockURLProtocol.lastRequest?.url?.path, "/Branding/Configuration")
    }

    // MARK: Quick Connect

    func test_quickConnectEnabled_decodesBareBooleanWithoutAToken() async throws {
        // A leftover token from before a sign-out must not ride along.
        let client = makeClient(accessToken: "previous-session")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, body: Data("true".utf8))
        }

        let enabled = try await client.quickConnectEnabled()

        XCTAssertTrue(enabled)
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.url?.path, "/QuickConnect/Enabled")
        XCTAssertFalse((request.value(forHTTPHeaderField: "Authorization") ?? "").contains("Token="))
    }

    /// The server builds the eventual session from the device fields in the
    /// header and throws without any of them, so they must be there even
    /// though no token is.
    func test_initiateQuickConnect_postsWithDeviceIdentityAndDecodesCode() async throws {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, body: Data(#"""
                {"Authenticated":false,"Secret":"abc123","Code":"482913","DeviceId":"d","DeviceName":"n",
                 "AppName":"a","AppVersion":"1","DateAdded":"2026-09-25T09:00:00.0000000Z"}
                """#.utf8))
        }

        let result = try await client.initiateQuickConnect()

        XCTAssertEqual(result, QuickConnectResult(secret: "abc123", code: "482913", authenticated: false))
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/QuickConnect/Initiate")
        let header = request.value(forHTTPHeaderField: "Authorization") ?? ""
        for field in ["Client=", "Device=", "DeviceId=", "Version="] {
            XCTAssertTrue(header.contains(field), "Missing \(field) in \(header)")
        }
        XCTAssertFalse(header.contains("Token="))
    }

    func test_quickConnectState_sendsSecretAsQuery() async throws {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request,
                value: QuickConnectResult(secret: "abc123", code: "482913", authenticated: true)
            )
        }

        let result = try await client.quickConnectState(secret: "abc123")

        XCTAssertTrue(result.authenticated)
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/QuickConnect/Connect")
        XCTAssertEqual(request.url?.query, "secret=abc123")
    }

    /// Jellyfin forgets a code 10 minutes after issuing it and answers 404,
    /// which `QuickConnectViewModel` reads as "expired". It must stay a raw
    /// `.http(404)` for that to work.
    func test_quickConnectState_unknownSecret_throwsHTTP404() async {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 404, body: Data(#""Unknown secret""#.utf8))
        }

        do {
            _ = try await client.quickConnectState(secret: "gone")
            XCTFail("Expected a 404")
        } catch JellyfinAPIError.http(status: 404, message: _) {
            // expected
        } catch {
            XCTFail("Expected .http(404), got \(error)")
        }
    }

    func test_authenticateWithQuickConnect_postsSecretAndStoresToken() async throws {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            let body = try JSONDecoder().decode([String: String].self, from: request.capturedHTTPBody ?? Data())
            XCTAssertEqual(body, ["Secret": "abc123"])
            return try MockURLProtocol.encodedJSONResponse(
                for: request,
                value: AuthenticationResult(user: UserDto(id: "user-1", name: "ben"), accessToken: "qc-token", serverId: nil)
            )
        }

        let result = try await client.authenticateWithQuickConnect(secret: "abc123")

        XCTAssertEqual(result.user.id, "user-1")
        let token = await client.accessToken
        XCTAssertEqual(token, "qc-token")
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/Users/AuthenticateWithQuickConnect")
    }

    /// A Quick Connect session has no password, so a 401 must not
    /// re-authenticate — least of all with a password sign-in this same client
    /// made earlier, which would silently swap users.
    func test_401_afterQuickConnect_doesNotReauthenticateWithEarlierPassword() async throws {
        let client = makeClient()
        var passwordSignIns = 0
        var quickConnectDone = false
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/AuthenticateByName":
                passwordSignIns += 1
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "someone-else", name: "other"), accessToken: "pw-token", serverId: nil)
                )
            case "/Users/AuthenticateWithQuickConnect":
                quickConnectDone = true
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "ben"), accessToken: "qc-token", serverId: nil)
                )
            default:
                XCTAssertTrue(quickConnectDone)
                return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
            }
        }

        try await client.authenticate(username: "other", password: "pw")
        try await client.authenticateWithQuickConnect(secret: "abc123")

        do {
            _ = try await client.userViews(userID: "user-1")
            XCTFail("Expected .notAuthenticated")
        } catch JellyfinAPIError.notAuthenticated {
            // expected
        } catch {
            XCTFail("Expected .notAuthenticated, got \(error)")
        }
        XCTAssertEqual(passwordSignIns, 1, "Only the explicit sign-in; the 401 must not replay it.")
    }

    /// No `userId`: naming one needs admin rights unless it's the caller,
    /// and leaving it out approves for whoever the token belongs to.
    func test_authorizeQuickConnect_postsCodeWithTokenAndNoUserID() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, body: Data("true".utf8))
        }

        let approved = try await client.authorizeQuickConnect(code: "482913")

        XCTAssertTrue(approved)
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/QuickConnect/Authorize")
        XCTAssertEqual(request.url?.query, "code=482913")
        XCTAssertTrue((request.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="tok""#))
    }

    /// With Quick Connect off, the server answers 401 — a refusal, not an
    /// expired token. One re-authentication at most, then `.notPermitted`,
    /// rather than the full ~7.5s backoff.
    func test_authorizeQuickConnect_persistent401_reauthenticatesOnceOnly() async throws {
        let client = makeClient()
        var signIns = 0
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/AuthenticateByName" {
                signIns += 1
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "ben"), accessToken: "tok-\(signIns)", serverId: nil)
                )
            }
            return MockURLProtocol.jsonResponse(for: request, status: 401, body: Data(#""Quick connect is disabled""#.utf8))
        }
        try await client.authenticate(username: "ben", password: "pw")

        do {
            _ = try await client.authorizeQuickConnect(code: "482913")
            XCTFail("Expected .notPermitted")
        } catch JellyfinAPIError.notPermitted {
            // expected
        } catch {
            XCTFail("Expected .notPermitted, got \(error)")
        }
        XCTAssertEqual(signIns, 2, "The explicit sign-in plus exactly one re-authentication.")
    }

    func test_currentUser_getsUsersMe() async throws {
        let client = makeClient(accessToken: "qc-token")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: UserDto(id: "user-1", name: "ben"))
        }

        let user = try await client.currentUser()

        XCTAssertEqual(user.id, "user-1")
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.url?.path, "/Users/Me")
        XCTAssertTrue((request.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="qc-token""#))
    }

    // MARK: 401 auto re-authentication
    //
    // Confirmed live against a heavily-shared public demo server: a
    // session token this client was issued can be invalidated
    // server-side with no action by this app at all. `sendRaw`'s 401
    // handling tries to recover from that transparently — see its own doc
    // comment for the full reasoning; these tests pin the observable
    // behavior. `authenticate(...)`'s own 401 (a wrong password at first
    // sign-in) staying a raw `.http` error is covered separately by
    // `test_authenticate_wrongCredentials_throwsHTTPError` above — that
    // request's `Authorization` header never carries a `Token="…"` clause,
    // so it never reaches any of this.

    /// A single 401 recovers with no visible error and no artificial delay
    /// (the first retry attempt, `attempt == 0`, skips the backoff sleep —
    /// see `reauthenticate(using:attempt:)`) — the request that triggered
    /// it just succeeds once retried with the fresh token.
    func test_401_singleFailure_reauthenticatesAndRetriesTransparently() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        var viewsRequestCount = 0
        var capturedRetryAuthHeader: String?
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Views":
                viewsRequestCount += 1
                if viewsRequestCount == 1 {
                    return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
                }
                capturedRetryAuthHeader = request.value(forHTTPHeaderField: "Authorization")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Users/AuthenticateByName":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-2")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        _ = try await client.userViews(userID: "user-1")

        XCTAssertEqual(viewsRequestCount, 2)
        XCTAssertEqual(capturedRetryAuthHeader, JellyfinAuthorization.headerValue(token: "token-2"))
        let tokenAfterRecovery = await client.accessToken
        XCTAssertEqual(tokenAfterRecovery, "token-2")
    }

    /// Every attempt (the original request and every retry) keeps 401ing —
    /// the backoff schedule eventually runs out and this surfaces as
    /// `.notAuthenticated`, a clean "you need to sign in again" rather than
    /// the raw HTML the server's own 401 page carries.
    func test_401_reauthenticationExhausted_throwsNotAuthenticated() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        var viewsRequestCount = 0
        var reauthRequestCount = 0
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Views":
                viewsRequestCount += 1
                return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
            case "/Users/AuthenticateByName":
                reauthRequestCount += 1
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-\(reauthRequestCount + 1)")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        do {
            _ = try await client.userViews(userID: "user-1")
            XCTFail("Expected .notAuthenticated")
        } catch JellyfinAPIError.notAuthenticated {
            // expected
        } catch {
            XCTFail("Expected .notAuthenticated, got \(error)")
        }

        // One original attempt plus one retry per backoff-schedule entry.
        XCTAssertEqual(viewsRequestCount, 5)
        XCTAssertEqual(reauthRequestCount, 4)
    }

    /// No prior successful `authenticate(...)` call means nothing to retry
    /// with — a 401 in that state (e.g. a token injected directly, as every
    /// other test in this file does via `makeClient(accessToken:)`) fails
    /// fast as `.notAuthenticated` rather than attempting to reauthenticate
    /// with credentials it doesn't have.
    func test_401_noRememberedCredentials_throwsNotAuthenticatedImmediately() async throws {
        let client = makeClient(accessToken: "injected-token")
        var requestCount = 0
        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
        }

        do {
            _ = try await client.userViews(userID: "user-1")
            XCTFail("Expected .notAuthenticated")
        } catch JellyfinAPIError.notAuthenticated {
            // expected
        } catch {
            XCTFail("Expected .notAuthenticated, got \(error)")
        }
        XCTAssertEqual(requestCount, 1, "nothing to retry with, so this shouldn't have attempted a reauth/retry at all")
    }

    /// Several requests 401ing around the same moment (e.g. `HomeViewModel
    /// .load()`'s multi-endpoint fan-out) must coalesce into a single
    /// re-authentication rather than each racing to hit
    /// `/Users/AuthenticateByName` independently.
    func test_401_concurrentFailures_coalesceIntoASingleReauthentication() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        let reauthCounter = RequestCounter()
        let newTokenRequests = RequestCounter()
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Views":
                // Answer by token, not by arrival order (#484): one request's
                // retry with the new token can reach the mock before the other
                // two originals, and refusing it by count signed in twice.
                if (request.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="token-1""#) {
                    return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
                }
                newTokenRequests.increment()
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Users/AuthenticateByName":
                reauthCounter.increment()
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-2")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        async let first = client.userViews(userID: "user-1")
        async let second = client.userViews(userID: "user-1")
        async let third = client.userViews(userID: "user-1")
        _ = try await (first, second, third)

        XCTAssertEqual(newTokenRequests.count, 3, "every request should have succeeded with the new token")
        XCTAssertEqual(reauthCounter.count, 1, "three concurrent 401s should share one reauthentication, not each trigger their own")
    }

    /// A request sent with the old token whose 401 comes back only after
    /// another request has already re-authenticated must retry with the new
    /// token, not sign in a second time. The concurrent test above reaches
    /// this ordering only by chance (it flaked on PR #426, 2026-11-05); here
    /// the first old-token request is held (`MockURLProtocol.holdsRequest`)
    /// until the other request's retry with the new token has arrived.
    func test_401_onATokenAlreadyReplaced_retriesWithoutReauthenticating() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        let oldTokenArrivals = RequestCounter()
        let reauthCounter = RequestCounter()
        let newTokenRequests = RequestCounter()
        MockURLProtocol.holdsRequest = { request in
            (request.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="token-1""#)
                && oldTokenArrivals.increment() == 1
        }
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Views":
                if (request.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="token-1""#) {
                    return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
                }
                // The other request's retry: the token has been replaced, so
                // let the held old-token request answer its 401 now.
                if newTokenRequests.increment() == 1 { MockURLProtocol.releaseHeldRequests() }
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Users/AuthenticateByName":
                reauthCounter.increment()
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-2")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        async let first = client.userViews(userID: "user-1")
        async let second = client.userViews(userID: "user-1")
        _ = try await (first, second)

        XCTAssertEqual(newTokenRequests.count, 2, "both requests should have retried with the new token")
        XCTAssertEqual(reauthCounter.count, 1, "a 401 on a token already replaced should retry with the new one, not sign in again")
    }

    /// A sign-in revokes the client's previous token as it lands, so a request
    /// still carrying that token can 401 before the sign-in's answer is back.
    /// It must wait for that sign-in and retry with its token, never sign in
    /// again (which would revoke the token the first sign-in returns, the one
    /// `AppState` saves). The sign-in is held until the old-token 401 has been
    /// answered; a second sign-in releases it at once, otherwise it's let go
    /// after a moment.
    func test_401_whileSigningIn_waitsForTheSignInInsteadOfSigningInAgain() async throws {
        let client = makeClient()
        await client.restoreSession(accessToken: "token-0", username: "demo", password: "pw")

        let signInArrivals = RequestCounter()
        let signIns = RequestCounter()
        let newTokenRequests = RequestCounter()
        MockURLProtocol.holdsRequest = { request in
            request.url?.path == "/Users/AuthenticateByName" && signInArrivals.increment() == 1
        }
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/AuthenticateByName":
                let number = signIns.increment()
                if number >= 2 { MockURLProtocol.releaseHeldRequests() }
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-\(number)")
                )
            case "/Users/user-1/Views":
                if (request.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="token-0""#) {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { MockURLProtocol.releaseHeldRequests() }
                    return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
                }
                newTokenRequests.increment()
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        let signIn = Task { try await client.authenticate(username: "demo", password: "pw") }
        // The sign-in is on its way (and held) before the old-token request.
        while MockURLProtocol.heldCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        _ = try await client.userViews(userID: "user-1")
        let result = try await signIn.value

        XCTAssertEqual(signIns.count, 1, "the 401 should have waited for the sign-in in flight, not signed in again")
        XCTAssertEqual(newTokenRequests.count, 1, "the request should have retried with the sign-in's token")
        let token = await client.accessToken
        XCTAssertEqual(token, result.accessToken, "the client keeps the token its sign-in returned")
    }

    private static let jellyfinHTML401Body = Data("""
    <html><body>Unauthorized (HTTP 401): Request not authorized; please log in first.</body></html>
    """.utf8)

    @discardableResult
    private func authenticateSuccessfully(_ client: JellyfinAPIClient, token: String) async throws -> AuthenticationResult {
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request,
                value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: token)
            )
        }
        return try await client.authenticate(username: "demo", password: "")
    }

    // MARK: ConnectivityMonitor reporting

    func test_transportFailure_reportsOffline() async {
        let client = makeClient()
        MockURLProtocol.requestHandler = { _ in throw URLError(.cannotConnectToHost) }

        do {
            _ = try await client.publicSystemInfo()
            XCTFail("Expected the transport error to propagate")
        } catch {
            // expected — URLError propagates unwrapped, see sendRaw's doc comment
        }
        XCTAssertTrue(ConnectivityMonitor.shared.isOffline)
    }

    /// A real HTTP response — success or an error status — means the
    /// server was reachable, so it must never be treated as offline.
    func test_httpErrorResponse_doesNotReportOffline() async {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }

        do {
            _ = try await client.publicSystemInfo()
            XCTFail("Expected the HTTP error to propagate")
        } catch {
            // expected
        }
        XCTAssertFalse(ConnectivityMonitor.shared.isOffline)
    }

    func test_healthCheck_hitsHealthEndpointUnauthenticated() async throws {
        let client = makeClient()
        var capturedRequest: URLRequest?
        MockURLProtocol.requestHandler = { request in
            capturedRequest = request
            return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("Healthy".utf8))
        }

        try await client.healthCheck()

        XCTAssertEqual(capturedRequest?.url?.path, "/health")
        XCTAssertEqual(capturedRequest?.httpMethod, "GET")
    }

    func test_successfulResponse_afterAPriorFailure_clearsOffline() async {
        let client = makeClient()
        MockURLProtocol.requestHandler = { _ in throw URLError(.notConnectedToInternet) }
        _ = try? await client.publicSystemInfo()
        XCTAssertTrue(ConnectivityMonitor.shared.isOffline)

        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: PublicSystemInfo())
        }
        _ = try? await client.publicSystemInfo()
        XCTAssertFalse(ConnectivityMonitor.shared.isOffline)
    }

    // MARK: Request construction

    func test_items_defaultQuery_isRecursiveSortedByNameAscending() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), JellyfinAuthorization.headerValue(token: "tok"))
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "user-1")
        XCTAssertEqual(capturedQuery["Recursive"], "true")
        XCTAssertEqual(capturedQuery["SortBy"], "SortName")
        XCTAssertEqual(capturedQuery["SortOrder"], "Ascending")
        XCTAssertNil(capturedQuery["ParentId"])
        XCTAssertNil(capturedQuery["SearchTerm"])
    }

    func test_items_appliesOptionalFiltersWhenProvided() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(
            userID: "user-1", parentID: "parent-1", includeItemTypes: ["Movie", "Series"],
            searchTerm: "arrival", limit: 5
        )
        XCTAssertEqual(capturedQuery["ParentId"], "parent-1")
        XCTAssertEqual(capturedQuery["IncludeItemTypes"], "Movie,Series")
        XCTAssertEqual(capturedQuery["SearchTerm"], "arrival")
        XCTAssertEqual(capturedQuery["Limit"], "5")
    }

    /// `Genres`/`Studios` are pipe-delimited, unlike every other joined
    /// param on `items(...)` (`IncludeItemTypes`/`Filters` are
    /// comma-delimited) — confirmed against Jellyfin's real `ItemsController`.
    func test_items_appliesGenresAndStudiosWithPipeDelimiter() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "user-1", genres: ["Action", "Sci-Fi"], studios: ["Marvel Studios"])
        XCTAssertEqual(capturedQuery["Genres"], "Action|Sci-Fi")
        XCTAssertEqual(capturedQuery["Studios"], "Marvel Studios")
    }

    /// `PersonTypes` is comma-delimited — unlike `Genres`/`Studios` above,
    /// confirmed against the real `ItemsController` signature.
    func test_items_appliesPersonAndPersonTypes() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "user-1", person: "Tom Hanks", personTypes: ["Actor"])
        XCTAssertEqual(capturedQuery["Person"], "Tom Hanks")
        XCTAssertEqual(capturedQuery["PersonTypes"], "Actor")
    }

    func test_items_sendsPersonIdsAndIds() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "u", personIDs: ["p1"], ids: ["s1", "s2"])
        XCTAssertEqual(capturedQuery["PersonIds"], "p1")
        XCTAssertEqual(capturedQuery["Ids"], "s1,s2")
    }

    /// AUDIO SUPPRESSION: `excludeItemTypes`/`mediaTypes` back `JellyfinAPIClient
    /// .audioItemTypeExclusions`'s use in `HomeViewModel`/`CollectionGridViewModel`.
    func test_items_appliesExcludeItemTypesAndMediaTypesWhenProvided() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "user-1", excludeItemTypes: ["Audio", "MusicAlbum"], mediaTypes: ["Video"])
        XCTAssertEqual(capturedQuery["ExcludeItemTypes"], "Audio,MusicAlbum")
        XCTAssertEqual(capturedQuery["MediaTypes"], "Video")
    }

    func test_items_omitsExcludeItemTypesAndMediaTypesWhenEmpty() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "user-1")
        XCTAssertNil(capturedQuery["ExcludeItemTypes"])
        XCTAssertNil(capturedQuery["MediaTypes"])
    }

    // MARK: resumeItems

    /// The Top Shelf asks its three lists for more than the rails do (M6).
    func test_listCalls_passTheFieldsAsked() async throws {
        let client = makeClient()
        var fields: [String] = []
        MockURLProtocol.requestHandler = { request in
            fields.append(request.queryDictionary["Fields"] ?? "")
            if request.url?.path.hasSuffix("/Items/Latest") == true {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: [BaseItemDto]())
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }
        _ = try await client.resumeItems(userID: "u", fields: JellyfinAPIClient.topShelfFields)
        _ = try await client.nextUp(userID: "u", fields: JellyfinAPIClient.topShelfFields)
        _ = try await client.latestItems(userID: "u", fields: JellyfinAPIClient.topShelfFields)
        XCTAssertEqual(fields, Array(repeating: JellyfinAPIClient.topShelfFields, count: 3))
    }

    func test_resumeItems_appliesExcludeItemTypesWhenProvided() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.resumeItems(userID: "user-1", excludeItemTypes: JellyfinAPIClient.audioItemTypeExclusions)
        XCTAssertEqual(capturedQuery["ExcludeItemTypes"], "Audio,AudioBook,MusicAlbum,MusicArtist,MusicGenre")
    }

    /// Jellyfin 12 lists the in-progress seasons and shows themselves among
    /// resume items; only video asks for what plays (Benjamin, 2026-10-07).
    func test_resumeItems_asksForVideoOnly() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.resumeItems(userID: "user-1")
        XCTAssertEqual(capturedQuery["MediaTypes"], "Video")
    }

    func test_resumeItems_omitsExcludeItemTypesWhenEmpty() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.resumeItems(userID: "user-1")
        XCTAssertNil(capturedQuery["ExcludeItemTypes"])
    }

    // MARK: searchHints

    func test_searchHints_hitsTheDedicatedEndpointWithExpectedQuery() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.url?.path, "/Search/Hints")
            return try MockURLProtocol.encodedJSONResponse(for: request, value: SearchHintResult(searchHints: [], totalRecordCount: 0))
        }

        _ = try await client.searchHints(userID: "user-1", term: "arrival", limit: 8)
        XCTAssertEqual(capturedQuery["searchTerm"], "arrival")
        XCTAssertEqual(capturedQuery["userId"], "user-1")
        XCTAssertEqual(capturedQuery["limit"], "8")
        XCTAssertEqual(capturedQuery["includeItemTypes"], "Movie,Series,Episode,BoxSet")
    }

    func test_searchHints_decodesResultFields() async throws {
        let client = makeClient()
        let hint = SearchHint(
            id: "episode-1", name: "Pilot", type: .episode, productionYear: 2019, series: "Arrival Series",
            primaryImageTag: "tag-1", thumbImageTag: "thumb-1", thumbImageItemId: "series-1"
        )
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: SearchHintResult(searchHints: [hint], totalRecordCount: 1))
        }

        let result = try await client.searchHints(userID: "user-1", term: "pilot")
        XCTAssertEqual(result.searchHints, [hint])
    }

    // MARK: Trailers (#34)

    func test_localTrailers_requestsTheItemsTrailerFiles() async throws {
        let client = makeClient()
        var capturedPath: String?
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedPath = request.url?.path
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: [
                BaseItemDto(id: "t1", name: "Trailer 1", type: .unknown),
                BaseItemDto(id: "t2", name: "Trailer 2", type: .unknown)
            ])
        }
        let trailers = try await client.localTrailers(userID: "u", itemID: "m")
        XCTAssertEqual(capturedPath, "/Items/m/LocalTrailers")
        XCTAssertEqual(capturedQuery["userId"], "u")
        XCTAssertEqual(trailers.map(\.id), ["t1", "t2"])
    }

    /// A season's own trailers count only if the seasons list asks for them.
    func test_seasons_askForTrailerFields() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }
        _ = try await client.seasons(seriesID: "s", userID: "u")
        XCTAssertEqual(capturedQuery["Fields"], "CanDelete,RecursiveItemCount,LocalTrailerCount,RemoteTrailers")
    }

    func test_item_requestsDetailFieldsIncludingMediaSourcesAndPeople() async throws {
        let client = makeClient()
        var capturedQuery: [String: String] = [:]
        let dto = BaseItemDto(id: "item-1", name: "Arrival", type: .movie)
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.url?.path, "/Users/user-1/Items/item-1")
            return try MockURLProtocol.encodedJSONResponse(for: request, value: dto)
        }

        let result = try await client.item(userID: "user-1", itemID: "item-1")
        XCTAssertEqual(result.id, "item-1")
        XCTAssertTrue((capturedQuery["Fields"] ?? "").contains("MediaSources"))
        XCTAssertTrue((capturedQuery["Fields"] ?? "").contains("People"), "Cast & Crew tab needs this")
        XCTAssertTrue((capturedQuery["Fields"] ?? "").contains("Taglines"), "About tab's tagline needs this")
    }

    func test_decodingFailure_surfacesAsDecodingError() async {
        let client = makeClient()
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, body: Data("{ not valid json".utf8))
        }

        do {
            _ = try await client.items(userID: "user-1")
            XCTFail("Expected a decoding error")
        } catch JellyfinAPIError.decoding {
            // expected
        } catch {
            XCTFail("Expected JellyfinAPIError.decoding, got \(error)")
        }
    }

    // MARK: streamURL (pure, no network)

    func test_streamURL_includesStaticFlagAndDeviceIdAlways() async {
        let client = makeClient()
        let url = await client.streamURL(itemID: "item-1", mediaSourceID: nil, container: nil)
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["Static"], "true")
        XCTAssertNotNil(query["DeviceId"])
        XCTAssertNil(query["MediaSourceId"])
        XCTAssertNil(query["Container"])
        XCTAssertNil(query["ApiKey"])
    }

    func test_streamURL_includesOptionalParamsAndApiKeyWhenSignedIn() async {
        let client = makeClient(accessToken: "tok")
        let url = await client.streamURL(itemID: "item-1", mediaSourceID: "src-1", container: "mkv")
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["MediaSourceId"], "src-1")
        XCTAssertEqual(query["Container"], "mkv")
        XCTAssertEqual(query["ApiKey"], "tok")
    }

    // MARK: resolveTranscodingURL (pure, no network)

    func test_resolveTranscodingURL_resolvesRelativePathAgainstBaseURL() async {
        let client = makeClient()
        let url = await client.resolveTranscodingURL("/videos/item-1/master.m3u8?PlaySessionId=sess-1")
        XCTAssertEqual(url?.scheme, "https")
        XCTAssertEqual(url?.host, "jellyfin.example.com")
        XCTAssertEqual(url?.path, "/videos/item-1/master.m3u8")
        XCTAssertEqual(URLRequest(url: url!).queryDictionary["PlaySessionId"], "sess-1")
    }

    /// Confirmed live against a server reverse-proxied under a subpath:
    /// `transcodingUrl` always comes back server-root-relative
    /// (Jellyfin has no awareness of a reverse proxy's own subpath), so a
    /// naive `URL(string:relativeTo:)` resolution — which treats a
    /// leading-`/` path as replacing the base URL's entire path per RFC
    /// 3986 — silently dropped the subpath and 404'd. Must append instead,
    /// same as `streamURL`'s `appendingPathComponent`.
    func test_resolveTranscodingURL_preservesBaseURLSubpath() async {
        let client = JellyfinAPIClient(
            baseURL: URL(string: "http://jellyfin.example.com/flix")!, accessToken: nil, session: MockURLProtocol.makeSession()
        )
        let url = await client.resolveTranscodingURL("/videos/item-1/master.m3u8?PlaySessionId=sess-1")
        XCTAssertEqual(url?.path, "/flix/videos/item-1/master.m3u8")
        XCTAssertEqual(URLRequest(url: url!).queryDictionary["PlaySessionId"], "sess-1")
    }

    // MARK: subtitleURL (pure, no network)

    func test_subtitleURL_buildsWellKnownRouteWithNoApiKeyWhenSignedOut() async {
        let client = makeClient()
        let url = await client.subtitleURL(itemID: "item-1", mediaSourceID: "src-1", streamIndex: 3, codec: "subrip")
        XCTAssertEqual(url?.path, "/Videos/item-1/src-1/Subtitles/3/Stream.srt")
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertNil(query["ApiKey"])
    }

    func test_subtitleURL_includesApiKeyWhenSignedIn() async {
        let client = makeClient(accessToken: "tok")
        let url = await client.subtitleURL(itemID: "item-1", mediaSourceID: "src-1", streamIndex: 3, codec: "subrip")
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["ApiKey"], "tok")
    }

    /// The extension has to match the stream's own codec (ass/ssa/vtt) so
    /// Jellyfin serves the sidecar file byte-for-byte rather than
    /// server-side converting it — anything else, including an absent
    /// codec, falls back to "srt", the most common external format.
    func test_subtitleURL_derivesFileExtensionFromCodec() async {
        let client = makeClient()
        let cases: [(String?, String)] = [("subrip", "srt"), ("ass", "ass"), ("ssa", "ssa"), ("webvtt", "vtt"), (nil, "srt"), ("mystery", "srt")]
        for (codec, expectedExtension) in cases {
            let url = await client.subtitleURL(itemID: "item-1", mediaSourceID: "src-1", streamIndex: 0, codec: codec)
            XCTAssertEqual(url?.path, "/Videos/item-1/src-1/Subtitles/0/Stream.\(expectedExtension)", "codec \(codec ?? "nil")")
        }
    }

    // MARK: MediaStream delivery method

    /// A verbatim `/PlaybackInfo` fragment from Jellyfin 10.11.11 on the
    /// transcode path. The two fields answer different questions and the app
    /// depends on both: `IsExternal` says where the stream lives in the library,
    /// `DeliveryMethod` how it reaches the player for the route just
    /// negotiated. An embedded ASS track on a transcode is `false`/`"External"`
    /// — not in a sidecar file, but the client has to fetch it anyway because
    /// the HLS carries no rendition for it.
    func test_mediaStream_decodesDeliveryMethodSeparatelyFromIsExternal() throws {
        let json = """
        {"MediaStreams":[\
        {"Index":0,"Type":"Subtitle","Codec":"subrip","IsExternal":true,"DeliveryMethod":"External"},\
        {"Index":6,"Type":"Subtitle","Codec":"ass","IsExternal":false,"DeliveryMethod":"External"},\
        {"Index":9,"Type":"Subtitle","Codec":"PGSSUB","IsExternal":false,"DeliveryMethod":"Encode"}]}
        """.data(using: .utf8)!

        let source = try JellyfinJSON.decoder.decode(MediaSourceInfo.self, from: json)
        let streams = try XCTUnwrap(source.mediaStreams)
        XCTAssertEqual(streams.map(\.deliveryMethod), ["External", "External", "Encode"])
        XCTAssertEqual(streams.map(\.isExternal), [true, false, false])
    }

    /// Direct Play Always sends no `DeviceProfile`, so the server has no route
    /// to describe and omits the field entirely.
    func test_mediaStream_decodesWithoutADeliveryMethod() throws {
        let json = #"{"MediaStreams":[{"Index":6,"Type":"Subtitle","Codec":"ass","IsExternal":false}]}"#.data(using: .utf8)!
        let source = try JellyfinJSON.decoder.decode(MediaSourceInfo.self, from: json)
        XCTAssertNil(source.mediaStreams?.first?.deliveryMethod)
    }

    // MARK: MediaAttachment decoding

    /// The payload is a verbatim `/PlaybackInfo` response body from Jellyfin
    /// 10.11.11, trimmed to the source's attachment list. `MediaAttachments`
    /// arrives on the transcode path as well as the direct-play one, which is
    /// what makes it usable for the routes where AetherEngine reports no fonts
    /// of its own.
    func test_mediaSourceInfo_decodesMediaAttachments() throws {
        let json = """
        {"Id":"src-1","MediaAttachments":[{"Codec":"ttf","CodecTag":"[0][0][0][0]","Index":9,        "FileName":"Sublime Regular.ttf","MimeType":"application/x-truetype-font",        "DeliveryUrl":"/Videos/src-1/src-1/Attachments/9"}]}
        """.data(using: .utf8)!

        let source = try JellyfinJSON.decoder.decode(MediaSourceInfo.self, from: json)
        XCTAssertEqual(source.mediaAttachments?.count, 1)
        let attachment = try XCTUnwrap(source.mediaAttachments?.first)
        XCTAssertEqual(attachment.index, 9)
        XCTAssertEqual(attachment.codec, "ttf")
        XCTAssertEqual(attachment.fileName, "Sublime Regular.ttf")
        XCTAssertEqual(attachment.mimeType, "application/x-truetype-font")
        XCTAssertTrue(JellyfinAPIClient.isFontAttachment(
            codec: attachment.codec, mimeType: attachment.mimeType, fileName: attachment.fileName
        ))
    }

    /// A source with no attachments at all is the overwhelmingly common case
    /// (4 of 932 MKVs in the library this was measured against carried any),
    /// and the field is simply absent on an older server.
    func test_mediaSourceInfo_decodesWithoutMediaAttachments() throws {
        let json = #"{"Id":"src-1"}"#.data(using: .utf8)!
        let source = try JellyfinJSON.decoder.decode(MediaSourceInfo.self, from: json)
        XCTAssertNil(source.mediaAttachments)
    }

    // MARK: attachmentURL (pure, no network)

    func test_attachmentURL_buildsWellKnownRouteWithNoApiKeyWhenSignedOut() async {
        let client = makeClient()
        let url = await client.attachmentURL(itemID: "item-1", mediaSourceID: "src-1", index: 9)
        XCTAssertEqual(url?.path, "/Videos/item-1/src-1/Attachments/9")
        XCTAssertNil(URLRequest(url: url!).queryDictionary["ApiKey"])
    }

    func test_attachmentURL_includesApiKeyWhenSignedIn() async {
        let client = makeClient(accessToken: "tok")
        let url = await client.attachmentURL(itemID: "item-1", mediaSourceID: "src-1", index: 9)
        XCTAssertEqual(URLRequest(url: url!).queryDictionary["ApiKey"], "tok")
    }

    // MARK: isFontAttachment (pure, no network)

    /// The three signals, each on its own: a container that reports only one of
    /// them still has to be recognised, since a face the app skips renders the
    /// script in a fallback one — the exact defect this route exists to fix.
    func test_isFontAttachment_acceptsAnySingleFontSignal() {
        // Codec alone. FFmpeg reports "ttf" for some OpenType faces too.
        for codec in ["ttf", "otf", "ttc", "otc", "TTF"] {
            XCTAssertTrue(
                JellyfinAPIClient.isFontAttachment(codec: codec, mimeType: nil, fileName: nil),
                "expected codec \(codec) to be a font"
            )
        }
        // MIME alone, across both the legacy `application/x-...` spellings and
        // the registered `font/` tree.
        for mime in [
            "application/x-truetype-font", "application/x-font-ttf", "application/x-font-truetype",
            "application/x-font-otf", "application/x-font-opentype", "application/vnd.ms-opentype",
            "application/font-sfnt", "application/x-font-sfnt", "font/ttf", "font/otf", "font/collection",
            "APPLICATION/X-TRUETYPE-FONT"
        ] {
            XCTAssertTrue(
                JellyfinAPIClient.isFontAttachment(codec: nil, mimeType: mime, fileName: nil),
                "expected MIME \(mime) to be a font"
            )
        }
        // Filename alone, which is all a hand-muxed file reliably carries.
        for name in ["Sublime Regular.ttf", "FZSEJW.TTF", "方正行黑简体.TTF", "face.otf", "pack.ttc"] {
            XCTAssertTrue(
                JellyfinAPIClient.isFontAttachment(codec: nil, mimeType: nil, fileName: name),
                "expected filename \(name) to be a font"
            )
        }
    }

    /// Cover art is the common non-font attachment, and the one that would
    /// otherwise cost a download for bytes `CTFontManager` can only refuse.
    /// WOFF is excluded for the same reason: it is a font, but not one
    /// `CTFontManagerRegisterFontsForURL` can register.
    func test_isFontAttachment_rejectsNonFontAttachments() {
        let cases: [(String?, String?, String?)] = [
            ("mjpeg", "image/jpeg", "cover.jpg"),
            ("png", "image/png", "cover.png"),
            (nil, "application/octet-stream", "readme.txt"),
            (nil, "font/woff2", "face.woff2"),
            (nil, nil, "face.woff"),
            (nil, nil, nil),
            (nil, nil, "no-extension")
        ]
        for (codec, mime, name) in cases {
            XCTAssertFalse(
                JellyfinAPIClient.isFontAttachment(codec: codec, mimeType: mime, fileName: name),
                "expected \(name ?? "nil") to not be a font"
            )
        }
    }

    /// Order is the container's, so the filter can't reshuffle what a script's
    /// own fallback chain depends on.
    func test_fontAttachments_keepsOnlyFontsInContainerOrder() {
        let attachments = [
            MediaAttachment(index: 0, codec: "mjpeg", fileName: "cover.jpg", mimeType: "image/jpeg"),
            MediaAttachment(index: 1, codec: "ttf", fileName: "A.ttf", mimeType: "application/x-truetype-font"),
            MediaAttachment(index: 2, codec: nil, fileName: "B.otf", mimeType: nil)
        ]
        XCTAssertEqual(JellyfinAPIClient.fontAttachments(in: attachments).map(\.index), [1, 2])
    }

    // MARK: isImageBasedSubtitleCodec (pure, no network)

    func test_isImageBasedSubtitleCodec_recognizesBitmapFormats() {
        for codec in ["pgssub", "hdmv_pgs_subtitle", "dvdsub", "dvd_subtitle", "dvbsub", "dvb_subtitle", "xsub", "PGSSUB"] {
            XCTAssertTrue(JellyfinAPIClient.isImageBasedSubtitleCodec(codec), "expected \(codec) to be image-based")
        }
    }

    func test_isImageBasedSubtitleCodec_falseForTextFormatsAndNil() {
        for codec: String? in ["subrip", "ass", "ssa", "webvtt", nil, "mystery"] {
            XCTAssertFalse(JellyfinAPIClient.isImageBasedSubtitleCodec(codec), "expected \(codec ?? "nil") to not be image-based")
        }
    }

    #if DOWNLOADS
    // MARK: downloadStreamURL (pure, no network)

    func test_downloadStreamURL_alwaysTranscodesToHEVCMp4Stereo() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd1080p, preset: .normal, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil
        )
        XCTAssertEqual(url?.path, "/Videos/item-1/stream.mp4")
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["Static"], "false")
        XCTAssertEqual(query["Container"], "mp4")
        XCTAssertEqual(query["VideoCodec"], "hevc")
        XCTAssertEqual(query["AudioCodec"], "aac")
        XCTAssertEqual(query["MaxAudioChannels"], "2")
        XCTAssertNotNil(query["DeviceId"])
    }

    func test_downloadStreamURL_omitsPlaySessionIdWhenNotProvided() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd1080p, preset: .normal, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertNil(query["PlaySessionId"])
    }

    func test_downloadStreamURL_includesPlaySessionIdWhenProvided() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd1080p, preset: .normal, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil,
            playSessionId: "session-123"
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["PlaySessionId"], "session-123")
    }

    func test_downloadStreamURL_capsResolutionAndBitrateToTierWhenSourceIsLarger() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: "src-1", audioStreamIndex: 2,
            resolution: .hd1080p, preset: .high, isSourceHDR: false,
            sourceWidth: 3840, sourceHeight: 2160, sourceBitrate: 50_000_000
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["MaxWidth"], "1920")
        XCTAssertEqual(query["MaxHeight"], "1080")
        XCTAssertEqual(query["VideoBitrate"], "4500000")
        XCTAssertEqual(query["AudioBitrate"], "160000")
        XCTAssertEqual(query["MediaSourceId"], "src-1")
        XCTAssertEqual(query["AudioStreamIndex"], "2")
    }

    /// Never upscale/inflate: a source below the requested tier keeps its
    /// own (lower) dimensions/bitrate rather than being padded up to the
    /// tier's max.
    func test_downloadStreamURL_neverExceedsSourceWhenSourceIsSmaller() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .uhd4K, preset: .high, isSourceHDR: false,
            sourceWidth: 1280, sourceHeight: 720, sourceBitrate: 2_000_000
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["MaxWidth"], "1280")
        XCTAssertEqual(query["MaxHeight"], "720")
        XCTAssertEqual(query["VideoBitrate"], "2000000")
    }

    /// `main10` for SDR sources too, not just HDR ones — 10-bit HEVC is
    /// more efficient at any source bit depth.
    func test_downloadStreamURL_alwaysRequestsMain10Profile() async {
        let client = makeClient()
        for isSourceHDR in [true, false] {
            let url = await client.downloadStreamURL(
                itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
                resolution: .hd1080p, preset: .normal, isSourceHDR: isSourceHDR,
                sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil
            )
            XCTAssertEqual(URLRequest(url: url!).queryDictionary["VideoProfile"], "main10")
        }
    }

    /// Only Data Saver sends a frame-rate cap; the other presets omit the
    /// param entirely rather than sending a permissive value.
    func test_downloadStreamURL_sendsMaxFramerateOnlyForDataSaver() async {
        let client = makeClient()
        let dataSaverURL = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd720p, preset: .dataSaver, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil
        )
        XCTAssertEqual(URLRequest(url: dataSaverURL!).queryDictionary["MaxFramerate"], "30")

        let normalURL = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd720p, preset: .normal, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil
        )
        XCTAssertNil(URLRequest(url: normalURL!).queryDictionary["MaxFramerate"])
    }

    /// #555: a 24fps film's rate reaches the request, so Jellyfin keeps
    /// 1080p Normal at 1920 wide.
    func test_downloadStreamURL_sendsSourceFrameRateAsMaxFramerate() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd1080p, preset: .normal, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil,
            sourceFrameRate: 23.976
        )
        XCTAssertEqual(URLRequest(url: url!).queryDictionary["MaxFramerate"], "24")
    }

    /// A source already inside the tier asks Jellyfin to copy the video
    /// track rather than re-encode it. Two things this pins, both learned
    /// from probing a real server:
    ///
    /// - `VideoCodec` must *include the source's own codec*, or Jellyfin
    ///   silently declines the copy.
    /// - The resolution/bitrate caps are still sent. Jellyfin ignores them
    ///   when it copies, and they're the only bound on the fallback if it
    ///   doesn't — dropping them turned a 1280×720 source into a 416×234,
    ///   343 Kbps file in live testing.
    func test_downloadStreamURL_streamCopiesVideoWhenSourceAlreadyFitsTier() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd720p, preset: .normal, isSourceHDR: false,
            sourceWidth: 1280, sourceHeight: 720, sourceBitrate: 1_200_000,
            sourceVideoCodec: "h264"
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["AllowVideoStreamCopy"], "true")
        XCTAssertEqual(query["VideoCodec"], "hevc,h264", "source codec must be offered or the copy is declined")
        XCTAssertEqual(query["MaxWidth"], "1280", "caps stay as a bound on a declined-copy fallback")
        XCTAssertEqual(query["MaxHeight"], "720")
        XCTAssertEqual(query["VideoBitrate"], "1200000")
        // Audio is still transcoded either way, so the output keeps the
        // MP4/AAC-stereo shape the offline path assumes.
        XCTAssertEqual(query["AudioCodec"], "aac")
        XCTAssertEqual(query["MaxAudioChannels"], "2")
        XCTAssertEqual(query["AudioBitrate"], "128000")
    }

    /// An HEVC source doesn't get a redundant second entry in `VideoCodec`.
    func test_downloadStreamURL_streamCopyOfHevcSource_doesNotDuplicateCodec() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd1080p, preset: .normal, isSourceHDR: false,
            sourceWidth: 1920, sourceHeight: 1080, sourceBitrate: 2_500_000,
            sourceVideoCodec: "hevc"
        )
        XCTAssertEqual(URLRequest(url: url!).queryDictionary["VideoCodec"], "hevc")
    }

    /// The ordinary transcode path asks for HEVC and nothing else.
    func test_downloadStreamURL_requestsHevcOnlyWhenNotStreamCopying() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd720p, preset: .normal, isSourceHDR: false,
            sourceWidth: 3840, sourceHeight: 2160, sourceBitrate: 30_000_000,
            sourceVideoCodec: "h264"
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertEqual(query["VideoCodec"], "hevc")
        XCTAssertNil(query["AllowVideoStreamCopy"])
    }

    /// An HDR source is never stream-copied, even when it otherwise fits:
    /// a copy would preserve HDR that `DownloadedItem.isHDR` reports as
    /// tone-mapped away.
    func test_downloadStreamURL_doesNotStreamCopyHDRSource() async {
        let client = makeClient()
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd720p, preset: .normal, isSourceHDR: true,
            sourceWidth: 1280, sourceHeight: 720, sourceBitrate: 1_200_000,
            sourceVideoCodec: "hevc"
        )
        let query = URLRequest(url: url!).queryDictionary
        XCTAssertNil(query["AllowVideoStreamCopy"])
        XCTAssertEqual(query["VideoBitrate"], "1200000")
    }

    func test_downloadStreamURL_includesApiKeyWhenSignedIn() async {
        let client = makeClient(accessToken: "tok")
        let url = await client.downloadStreamURL(
            itemID: "item-1", mediaSourceID: nil, audioStreamIndex: nil,
            resolution: .hd1080p, preset: .normal, isSourceHDR: false,
            sourceWidth: nil, sourceHeight: nil, sourceBitrate: nil
        )
        XCTAssertEqual(URLRequest(url: url!).queryDictionary["ApiKey"], "tok")
    }

    #endif

    // MARK: makeImageURLBuilder

    func test_makeImageURLBuilder_snapshotsCurrentBaseURLAndToken() async {
        let client = makeClient(accessToken: "tok")
        let builder = await client.makeImageURLBuilder()
        XCTAssertEqual(builder.baseURL, baseURL)
        XCTAssertEqual(builder.accessToken, "tok")
    }

    // MARK: Playback progress reporting (no-content responses)

    private struct DecodedProgressBody: Decodable {
        let ItemId: String
        let PositionTicks: Int64
        let IsPaused: Bool
    }

    func test_reportPlaybackStopped_sendsPositionAndSucceedsOnNoContentResponse() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/Sessions/Playing/Stopped")
            let body = try JSONDecoder().decode(DecodedProgressBody.self, from: request.capturedHTTPBody ?? Data())
            XCTAssertEqual(body.ItemId, "item-1")
            XCTAssertEqual(body.PositionTicks, 12_345)
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.reportPlaybackStopped(itemID: "item-1", positionTicks: 12_345)
    }

    /// The active session should reflect which version is actually
    /// streaming (see `PlayerViewModel.activeMediaSourceID`'s doc comment),
    /// not just the item — checked once here for `reportPlaybackStopped`;
    /// `reportPlaybackStart`/`reportPlaybackProgress` share the exact same
    /// `PlaybackProgressRequest` encoding.
    func test_reportPlaybackStopped_includesMediaSourceIdWhenProvided() async throws {
        let client = makeClient(accessToken: "tok")
        struct DecodedBodyWithSource: Decodable { let MediaSourceId: String? }
        var decoded: DecodedBodyWithSource?
        MockURLProtocol.requestHandler = { request in
            decoded = try JSONDecoder().decode(DecodedBodyWithSource.self, from: request.capturedHTTPBody ?? Data())
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.reportPlaybackStopped(itemID: "item-1", positionTicks: 12_345, mediaSourceID: "src-1080p")

        XCTAssertEqual(decoded?.MediaSourceId, "src-1080p")
    }

    /// `nil` by default (Direct Play Always never negotiates a session);
    /// only "Allow Transcoding" mode has a real `PlaySessionId` to pass —
    /// see `PlaybackProgressRequest.playSessionId`'s doc comment. Checked
    /// once here, same "shares the exact same encoding" reasoning as the
    /// `MediaSourceId` test above.
    func test_reportPlaybackStopped_omitsPlaySessionIdWhenNotProvided() async throws {
        let client = makeClient(accessToken: "tok")
        struct DecodedBodyWithSession: Decodable { let PlaySessionId: String? }
        var decoded: DecodedBodyWithSession?
        MockURLProtocol.requestHandler = { request in
            decoded = try JSONDecoder().decode(DecodedBodyWithSession.self, from: request.capturedHTTPBody ?? Data())
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.reportPlaybackStopped(itemID: "item-1", positionTicks: 12_345)

        XCTAssertNil(decoded?.PlaySessionId)
    }

    func test_reportPlaybackStopped_includesPlaySessionIdWhenProvided() async throws {
        let client = makeClient(accessToken: "tok")
        struct DecodedBodyWithSession: Decodable { let PlaySessionId: String? }
        var decoded: DecodedBodyWithSession?
        MockURLProtocol.requestHandler = { request in
            decoded = try JSONDecoder().decode(DecodedBodyWithSession.self, from: request.capturedHTTPBody ?? Data())
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.reportPlaybackStopped(itemID: "item-1", positionTicks: 12_345, playSessionID: "sess-1")

        XCTAssertEqual(decoded?.PlaySessionId, "sess-1")
    }

    // MARK: updateUserData (offline sync — no active-session requirement)

    func test_updateUserData_sendsPositionPlayedAndPercentage() async throws {
        let client = makeClient(accessToken: "tok")
        struct DecodedBody: Decodable { let PlaybackPositionTicks: Int64; let Played: Bool; let PlayedPercentage: Double }
        var decoded: DecodedBody?
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/Users/user-1/Items/item-1/UserData")
            XCTAssertEqual(request.httpMethod, "POST")
            decoded = try JSONDecoder().decode(DecodedBody.self, from: request.capturedHTTPBody ?? Data())
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.updateUserData(itemID: "item-1", userID: "user-1", positionTicks: 98_765, isPlayed: true, playedPercentage: 87.5)

        XCTAssertEqual(decoded?.PlaybackPositionTicks, 98_765)
        XCTAssertEqual(decoded?.Played, true)
        XCTAssertEqual(decoded?.PlayedPercentage, 87.5)
    }

    func test_playbackInfo_includesMediaSourceIdInRequestBodyWhenProvided() async throws {
        let client = makeClient(accessToken: "tok")
        struct DecodedPlaybackInfoBody: Decodable { let UserId: String; let MediaSourceId: String? }
        var decoded: DecodedPlaybackInfoBody?
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/Items/item-1/PlaybackInfo")
            decoded = try JSONDecoder().decode(DecodedPlaybackInfoBody.self, from: request.capturedHTTPBody ?? Data())
            return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaybackInfoResponse())
        }

        _ = try await client.playbackInfo(itemID: "item-1", userID: "user-1", mediaSourceID: "src-1080p")

        XCTAssertEqual(decoded?.UserId, "user-1")
        XCTAssertEqual(decoded?.MediaSourceId, "src-1080p")
    }

    func test_playbackInfo_omitsMediaSourceIdWhenNotProvided() async throws {
        let client = makeClient(accessToken: "tok")
        struct DecodedPlaybackInfoBody: Decodable { let MediaSourceId: String? }
        var decoded: DecodedPlaybackInfoBody?
        MockURLProtocol.requestHandler = { request in
            decoded = try JSONDecoder().decode(DecodedPlaybackInfoBody.self, from: request.capturedHTTPBody ?? Data())
            return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaybackInfoResponse())
        }

        _ = try await client.playbackInfo(itemID: "item-1", userID: "user-1")

        XCTAssertNil(decoded?.MediaSourceId)
    }

    /// Direct Play Always never passes `deviceProfile`/`maxStreamingBitrate`
    /// — this pins that the resulting request body is byte-for-byte
    /// identical to the app's original, non-negotiated shape (no
    /// `DeviceProfile`/`MaxStreamingBitrate` keys at all, not even `null`).
    func test_playbackInfo_directPlayAlways_omitsDeviceProfileAndMaxStreamingBitrate() async throws {
        let client = makeClient(accessToken: "tok")
        var rawBody: [String: Any]?
        MockURLProtocol.requestHandler = { request in
            rawBody = try JSONSerialization.jsonObject(with: request.capturedHTTPBody ?? Data()) as? [String: Any]
            return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaybackInfoResponse())
        }

        _ = try await client.playbackInfo(itemID: "item-1", userID: "user-1")

        XCTAssertNil(rawBody?["DeviceProfile"])
        XCTAssertNil(rawBody?["MaxStreamingBitrate"])
    }

    /// "Allow Transcoding" mode sends a real `DeviceProfile` (built by
    /// `DeviceProfileBuilder`) plus the user's bitrate cap — round-trips
    /// both through the wire encoding to confirm PascalCase keys and
    /// nested-array structure survive.
    func test_playbackInfo_allowTranscoding_sendsDeviceProfileAndMaxStreamingBitrate() async throws {
        let client = makeClient(accessToken: "tok")
        // Property names are camelCase, not PascalCase like this file's
        // other `Decoded...Body` structs — those decode with a plain
        // `JSONDecoder()` (no key transform, so PascalCase JSON matches
        // PascalCase properties directly), but `DeviceProfile` and its
        // nested types are only `Codable` correctly through
        // `JellyfinJSON.decoder`'s custom PascalCase-to-camelCase key
        // strategy, which this wrapper needs too so its own two fields
        // decode alongside the nested type in one pass.
        struct DecodedProfileBody: Decodable {
            let maxStreamingBitrate: Int?
            let deviceProfile: DeviceProfile
        }
        var decoded: DecodedProfileBody?
        MockURLProtocol.requestHandler = { request in
            decoded = try JellyfinJSON.decoder.decode(DecodedProfileBody.self, from: request.capturedHTTPBody ?? Data())
            return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaybackInfoResponse())
        }

        _ = try await client.playbackInfo(
            itemID: "item-1", userID: "user-1",
            deviceProfile: DeviceProfileBuilder.build(maxStreamingBitrate: 10_000_000), maxStreamingBitrate: 10_000_000
        )

        XCTAssertEqual(decoded?.maxStreamingBitrate, 10_000_000)
        XCTAssertFalse(decoded?.deviceProfile.directPlayProfiles.isEmpty ?? true)
        XCTAssertFalse(decoded?.deviceProfile.transcodingProfiles.isEmpty ?? true)
    }

    func test_currentSession_filtersByDeviceIdAndReturnsFirstMatch() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/Sessions")
            XCTAssertEqual(request.queryDictionary["DeviceId"], "device-1")
            let session = SessionInfoDto(
                id: "sess-1", deviceId: "device-1",
                playState: PlayStateInfoDto(mediaSourceId: "src-1", playMethod: "Transcode"),
                transcodingInfo: TranscodingInfoDto(videoCodec: "h264")
            )
            return try MockURLProtocol.encodedJSONResponse(for: request, value: [session])
        }

        let session = try await client.currentSession(deviceID: "device-1")

        XCTAssertEqual(session?.playState?.playMethod, "Transcode")
        XCTAssertEqual(session?.transcodingInfo?.videoCodec, "h264")
    }

    func test_currentSession_noActiveSession_returnsNil() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: [SessionInfoDto]())
        }

        let session = try await client.currentSession(deviceID: "device-1")

        XCTAssertNil(session)
    }

    func test_currentSession_populatesTranscodingInfoCompletionPercentage() async throws {
        // Confirmed live that `TranscodingInfo.CompletionPercentage`
        // populates for a plain download transcode stream, not just real
        // playback — this just pins the decode of that field so a schema
        // regression doesn't silently break `DownloadManager`'s polling.
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            let session = SessionInfoDto(
                id: "sess-1", deviceId: "device-1",
                transcodingInfo: TranscodingInfoDto(videoCodec: "hevc", completionPercentage: 42.5)
            )
            return try MockURLProtocol.encodedJSONResponse(for: request, value: [session])
        }

        let session = try await client.currentSession(deviceID: "device-1")

        XCTAssertEqual(session?.transcodingInfo?.completionPercentage, 42.5)
    }

    func test_pingDownloadTranscode_pingsPlaySessionIdViaQueryParam() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedRequest: URLRequest?
        MockURLProtocol.requestHandler = { request in
            capturedRequest = request
            return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
        }

        try await client.pingDownloadTranscode(playSessionId: "session-123")

        XCTAssertEqual(capturedRequest?.url?.path, "/Sessions/Playing/Ping")
        let components = capturedRequest?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        XCTAssertEqual(components?.queryItems, [URLQueryItem(name: "playSessionId", value: "session-123")])
        // A dedicated keep-alive ping, not the real playback-progress
        // endpoint — no body at all, so nothing for the server to
        // misinterpret as watched progress. See `pingDownloadTranscode`'s
        // own doc comment for why this matters.
        XCTAssertTrue((capturedRequest?.capturedHTTPBody ?? Data()).isEmpty)
    }

    func test_reportPlaybackProgress_serverError_throwsHTTPError() async {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }

        do {
            try await client.reportPlaybackProgress(itemID: "item-1", positionTicks: 0, isPaused: false)
            XCTFail("Expected a thrown error")
        } catch let JellyfinAPIError.http(status, _) {
            XCTAssertEqual(status, 500)
        } catch {
            XCTFail("Expected JellyfinAPIError.http, got \(error)")
        }
    }

    // MARK: Favorite / watched status

    func test_setFavorite_true_postsToFavoriteItemsPath() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/Users/user-1/FavoriteItems/item-1")
            return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
        }

        try await client.setFavorite(true, itemID: "item-1", userID: "user-1")
    }

    func test_setFavorite_false_deletesFromFavoriteItemsPath() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.path, "/Users/user-1/FavoriteItems/item-1")
            return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
        }

        try await client.setFavorite(false, itemID: "item-1", userID: "user-1")
    }

    func test_setWatched_true_postsToPlayedItemsPath() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/Users/user-1/PlayedItems/item-1")
            return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
        }

        try await client.setWatched(true, itemID: "item-1", userID: "user-1")
    }

    func test_setWatched_false_deletesFromPlayedItemsPath() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.path, "/Users/user-1/PlayedItems/item-1")
            return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
        }

        try await client.setWatched(false, itemID: "item-1", userID: "user-1")
    }

    // MARK: Deletion

    func test_deleteItem_sendsDeleteToItemsPath() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            // `/Items/{id}` — deliberately *not* under `/Users/{userId}/`
            // like the favorite/watched writes above; deletion isn't
            // per-user state, and the server identifies the caller from the
            // auth header alone.
            XCTAssertEqual(request.url?.path, "/Items/item-1")
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.deleteItem(itemID: "item-1")
    }

    /// A token that really has gone stale mid-session still recovers on the
    /// delete path — the reduced reauth budget is one attempt, not zero.
    func test_deleteItem_401_thenSuccess_recoversTransparently() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        var deleteRequestCount = 0
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Items/item-1":
                deleteRequestCount += 1
                if deleteRequestCount == 1 {
                    return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
                }
                return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
            case "/Users/AuthenticateByName":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-2")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        try await client.deleteItem(itemID: "item-1")
        XCTAssertEqual(deleteRequestCount, 2)
    }

    /// The case this whole `maxReauthAttempts` mechanism exists for.
    /// Jellyfin answers "you may not delete this" with **401**, the same
    /// status as an expired token — so without the reduced budget, a
    /// permission failure would re-sign-in four times over ~7.5s and then
    /// surface as `.notAuthenticated`, which sends the user to the login
    /// screen for pressing a button they weren't allowed to press.
    func test_deleteItem_persistent401_throwsNotPermittedAfterOneReauth() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        var deleteRequestCount = 0
        var reauthRequestCount = 0
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Items/item-1":
                deleteRequestCount += 1
                return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
            case "/Users/AuthenticateByName":
                reauthRequestCount += 1
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-2")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        do {
            try await client.deleteItem(itemID: "item-1")
            XCTFail("Expected .notPermitted")
        } catch JellyfinAPIError.notPermitted {
            // expected
        } catch {
            XCTFail("Expected .notPermitted, got \(error)")
        }

        // The original attempt plus exactly one retry — not the five a
        // full-budget request would have made.
        XCTAssertEqual(deleteRequestCount, 2)
        XCTAssertEqual(reauthRequestCount, 1)
    }

    /// The reduced budget is scoped to `deleteItem` and must not have
    /// quietly become everyone's behavior.
    func test_otherRequests_keepFullReauthBudget() async throws {
        let client = makeClient()
        _ = try await authenticateSuccessfully(client, token: "token-1")

        var viewsRequestCount = 0
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Views":
                viewsRequestCount += 1
                return MockURLProtocol.jsonResponse(for: request, status: 401, body: Self.jellyfinHTML401Body)
            case "/Users/AuthenticateByName":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: AuthenticationResult(user: UserDto(id: "user-1", name: "demo"), accessToken: "token-2")
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }

        do {
            _ = try await client.userViews(userID: "user-1")
            XCTFail("Expected .notAuthenticated")
        } catch JellyfinAPIError.notAuthenticated {
            // expected — and notably *not* `.notPermitted`
        } catch {
            XCTFail("Expected .notAuthenticated, got \(error)")
        }
        XCTAssertEqual(viewsRequestCount, 5)
    }

    /// `CanDelete` and `RecursiveItemCount` have to actually be asked for —
    /// Jellyfin leaves both `nil` otherwise, which would silently hide the
    /// delete affordance from everyone.
    func test_item_requestsCanDeleteAndRecursiveItemCountFields() async throws {
        let client = makeClient(accessToken: "tok")
        // Captured and asserted *after* the request, rather than inside the
        // handler — the same shape `test_pingDownloadTranscode...` uses.
        var capturedRequest: URLRequest?
        MockURLProtocol.requestHandler = { request in
            capturedRequest = request
            return try MockURLProtocol.encodedJSONResponse(
                for: request,
                value: BaseItemDto(id: "item-1", name: "Movie", type: .movie)
            )
        }

        _ = try await client.item(userID: "user-1", itemID: "item-1")

        let components = capturedRequest?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let fields = components?.queryItems?.first { $0.name == "Fields" }?.value ?? ""
        XCTAssertTrue(fields.contains("CanDelete"), "Fields was \(fields)")
        XCTAssertTrue(fields.contains("RecursiveItemCount"), "Fields was \(fields)")
    }

    /// The same two fields on the season list, which is where a show page's
    /// Season delete row and its "all {n} episodes" copy come from. Without
    /// them every season reads as undeletable and the row never appears.
    func test_seasons_requestsCanDeleteAndRecursiveItemCountFields() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedRequest: URLRequest?
        MockURLProtocol.requestHandler = { request in
            capturedRequest = request
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0)
            )
        }

        _ = try await client.seasons(seriesID: "series-1", userID: "user-1")

        let components = capturedRequest?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        XCTAssertEqual(components?.path, "/Shows/series-1/Seasons")
        let fields = components?.queryItems?.first { $0.name == "Fields" }?.value ?? ""
        XCTAssertTrue(fields.contains("CanDelete"), "Fields was \(fields)")
        XCTAssertTrue(fields.contains("RecursiveItemCount"), "Fields was \(fields)")
    }

    // MARK: - Playlists

    func test_playlistUserPermissions_ownerGetsCanEditTrue() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/Playlists/playlist-1/Users/user-1")
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true)
            )
        }

        let permissions = try await client.playlistUserPermissions(playlistID: "playlist-1", userID: "user-1")
        XCTAssertEqual(permissions?.canEdit, true)
    }

    /// A 404 ("permissions not found") means "no permission", not a
    /// request failure — Jellyfin returns this for a user who is neither
    /// the owner nor shared on the playlist at all (see
    /// `PlaylistsController.GetPlaylistUser`), and this app's own web
    /// counterpart (`itemHelper.js`'s `canEditPlaylist`) treats it the
    /// same way.
    func test_playlistUserPermissions_404_returnsNilRatherThanThrowing() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 404, body: Data())
        }

        let permissions = try await client.playlistUserPermissions(playlistID: "playlist-1", userID: "user-1")
        XCTAssertNil(permissions)
    }

    func test_removePlaylistItems_sendsDeleteWithCommaJoinedEntryIds() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedRequest: URLRequest?
        MockURLProtocol.requestHandler = { request in
            capturedRequest = request
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.removePlaylistItems(playlistID: "playlist-1", entryIDs: ["entry-1", "entry-2"])

        XCTAssertEqual(capturedRequest?.httpMethod, "DELETE")
        XCTAssertEqual(capturedRequest?.url?.path, "/Playlists/playlist-1/Items")
        let components = capturedRequest?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        XCTAssertEqual(components?.queryItems?.first { $0.name == "entryIds" }?.value, "entry-1,entry-2")
    }

    /// Unlike `deleteItem`'s ambiguous 401, Jellyfin reports a playlist
    /// permission refusal as a clean 403 — remapped to `.notPermitted`
    /// directly here, with no reauth-budget dance needed the way
    /// `deleteItem` needs for its own ambiguous 401.
    func test_removePlaylistItems_403_throwsNotPermitted() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 403, body: Data())
        }

        do {
            try await client.removePlaylistItems(playlistID: "playlist-1", entryIDs: ["entry-1"])
            XCTFail("Expected .notPermitted")
        } catch JellyfinAPIError.notPermitted {
            // expected
        } catch {
            XCTFail("Expected .notPermitted, got \(error)")
        }
    }

    // MARK: Playlists — the "Add to Playlist" picker's data

    /// Builds a `Playlist`-typed DTO for the `editablePlaylists` tests.
    private func playlistDTO(_ id: String, mediaType: String = "Video") -> BaseItemDto {
        var dto = BaseItemDto(id: id, name: id.capitalized, type: .playlist)
        dto.mediaType = mediaType
        return dto
    }

    /// Routes the three request shapes `editablePlaylists` makes: one
    /// browse, then — per playlist — a permission lookup and a membership
    /// lookup. `canEditByPlaylistID` decides each permission answer (a
    /// missing entry becomes Jellyfin's own 404 "permissions not found");
    /// `memberIDsByPlaylistID` decides what each playlist reports holding.
    ///
    /// The handler is installed once and never reassigned, and captures
    /// nothing mutable: the fan-out calls it from several threads at once,
    /// and mutating a captured local from an `@MainActor` test here is the
    /// documented way to hang the whole run with no crash message. Every
    /// assertion below is therefore made on the returned value.
    private func installEditablePlaylistsHandler(
        browse: [BaseItemDto],
        canEditByPlaylistID: [String: Bool],
        memberIDsByPlaylistID: [String: [String]] = [:]
    ) {
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/Items") {
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: BaseItemDtoQueryResult(items: browse, totalRecordCount: browse.count)
                )
            }
            // `GET /Playlists/{id}` — membership, no "/Users/" segment.
            guard path.contains("/Users/") else {
                let playlistID = String(path.dropFirst("/Playlists/".count))
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: PlaylistDto(itemIds: memberIDsByPlaylistID[playlistID])
                )
            }
            let playlistID = path
                .replacingOccurrences(of: "/Playlists/", with: "")
                .components(separatedBy: "/Users/").first ?? ""
            guard let canEdit = canEditByPlaylistID[playlistID] else {
                return MockURLProtocol.jsonResponse(for: request, status: 404, body: Data())
            }
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: canEdit)
            )
        }
    }

    /// The picker's whole permission gate: a playlist the user can see is
    /// not necessarily one they can add to. Also pins the *order* — the
    /// concurrent fan-out yields in completion order, so the result has to
    /// be re-derived from the browse order or the picker's rows would
    /// shuffle between openings.
    func test_editablePlaylists_keepsOnlyEditableOnesInBrowseOrder() async throws {
        let client = makeClient(accessToken: "tok")
        let browse = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot"].map { playlistDTO($0) }
        installEditablePlaylistsHandler(
            browse: browse,
            canEditByPlaylistID: [
                "alpha": true,
                // "bravo" has no record at all — a 404.
                "charlie": false,
                "delta": true,
                "echo": false,
                "foxtrot": true
            ]
        )

        let editable = try await client.editablePlaylists(userID: "user-1")

        XCTAssertEqual(editable.map(\.item.id), ["alpha", "delta", "foxtrot"])
    }

    /// Audio playlists are dropped before the permission fan-out even runs.
    /// Asserted on the result rather than by counting requests: this handler
    /// would happily answer `canEdit: true` for the audio one, so its
    /// absence can only be the filter.
    func test_editablePlaylists_dropsAudioPlaylistsEvenWhenEditable() async throws {
        let client = makeClient(accessToken: "tok")
        let browse = [playlistDTO("video-list"), playlistDTO("music-list", mediaType: "Audio")]
        installEditablePlaylistsHandler(
            browse: browse,
            canEditByPlaylistID: ["video-list": true, "music-list": true]
        )

        let editable = try await client.editablePlaylists(userID: "user-1")

        XCTAssertEqual(editable.map(\.item.id), ["video-list"])
    }

    /// One flaky permission check must not take down the whole picker — it
    /// reads as "not editable", the same fail-soft rule
    /// `collectionsContaining` settled on after a single bad response there
    /// failed an entire detail page's rail.
    func test_editablePlaylists_permissionCheckFailure_treatsThatPlaylistAsNotEditable() async throws {
        let client = makeClient(accessToken: "tok")
        let browse = [playlistDTO("good"), playlistDTO("flaky")]
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/Items") {
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: BaseItemDtoQueryResult(items: browse, totalRecordCount: browse.count)
                )
            }
            if path.contains("flaky") {
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true)
            )
        }

        let editable = try await client.editablePlaylists(userID: "user-1")

        XCTAssertEqual(editable.map(\.item.id), ["good"])
    }

    /// The initial browse is the one request that *can* fail the call —
    /// there's nothing to fail soft to when there's no list at all.
    func test_editablePlaylists_browseFailure_throws() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }

        do {
            _ = try await client.editablePlaylists(userID: "user-1")
            XCTFail("Expected the browse failure to propagate")
        } catch {
            // expected
        }
    }

    func test_editablePlaylists_requestsOnlyPlaylistTypedItems() async throws {
        let client = makeClient(accessToken: "tok")
        installEditablePlaylistsHandler(browse: [], canEditByPlaylistID: [:])

        _ = try await client.editablePlaylists(userID: "user-1")

        let request = MockURLProtocol.lastRequest
        XCTAssertEqual(request?.url?.path, "/Users/user-1/Items")
        XCTAssertEqual(request?.queryDictionary["IncludeItemTypes"], "Playlist")
        XCTAssertEqual(request?.queryDictionary["SortBy"], "SortName")
    }

    /// Each editable playlist comes back paired with what it already holds,
    /// which is what lets the picker grey out a destination the target is
    /// already in.
    func test_editablePlaylists_reportsWhatEachPlaylistAlreadyHolds() async throws {
        let client = makeClient(accessToken: "tok")
        installEditablePlaylistsHandler(
            browse: [playlistDTO("alpha"), playlistDTO("bravo")],
            canEditByPlaylistID: ["alpha": true, "bravo": true],
            memberIDsByPlaylistID: ["alpha": ["movie-1", "movie-2"]]
        )

        let editable = try await client.editablePlaylists(userID: "user-1")

        XCTAssertEqual(editable.first { $0.item.id == "alpha" }?.memberItemIDs, ["movie-1", "movie-2"])
        // A playlist with no members at all omits the key entirely.
        XCTAssertEqual(editable.first { $0.item.id == "bravo" }?.memberItemIDs, [])
    }

    /// Membership fails **open** — the opposite direction to the permission
    /// check beside it. A lost membership request should cost the user a
    /// possible duplicate, never the ability to add at all, so the playlist
    /// stays in the list with an empty member set rather than dropping out.
    func test_editablePlaylists_membershipFailure_keepsThePlaylistWithNoKnownMembers() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/Items") {
                let browse = [BaseItemDto(id: "alpha", name: "Alpha", type: .playlist)]
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: BaseItemDtoQueryResult(items: browse, totalRecordCount: browse.count)
                )
            }
            guard path.contains("/Users/") else {
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true)
            )
        }

        let editable = try await client.editablePlaylists(userID: "user-1")

        XCTAssertEqual(editable.map(\.item.id), ["alpha"])
        XCTAssertEqual(editable.first?.memberItemIDs, [])
    }

    func test_playlistMemberIDs_readsThePlaylistDtoRatherThanItsFullItemList() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistDto(itemIds: ["a", "b"])
            )
        }

        let ids = try await client.playlistMemberIDs(playlistID: "playlist-1")

        XCTAssertEqual(ids, ["a", "b"])
        // The lightweight `PlaylistDto` endpoint, not `/Items` — see that
        // method's doc comment for why the distinction matters.
        XCTAssertEqual(MockURLProtocol.lastRequest?.url?.path, "/Playlists/playlist-1")
    }

    /// Omitting `seasonID` widens the request to the whole series, which is
    /// how `AddToPlaylistViewModel` learns what "add the whole show" covers.
    func test_episodes_withoutASeasonID_omitsTheSeasonQueryItem() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0)
            )
        }

        _ = try await client.episodes(seriesID: "series-1", userID: "user-1", fields: "")

        let request = MockURLProtocol.lastRequest
        XCTAssertEqual(request?.url?.path, "/Shows/series-1/Episodes")
        XCTAssertNil(request?.queryDictionary["seasonId"])
    }

    func test_addItemsToPlaylist_sendsPostWithCommaJoinedIdsAndUserId() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await client.addItemsToPlaylist(
            playlistID: "playlist-1", itemIDs: ["item-1", "item-2"], userID: "user-1"
        )

        let request = MockURLProtocol.lastRequest
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.url?.path, "/Playlists/playlist-1/Items")
        XCTAssertEqual(request?.queryDictionary["ids"], "item-1,item-2")
        XCTAssertEqual(request?.queryDictionary["userId"], "user-1")
    }

    /// Same clean 403 as `removePlaylistItems`, remapped the same way.
    func test_addItemsToPlaylist_403_throwsNotPermitted() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 403, body: Data())
        }

        do {
            try await client.addItemsToPlaylist(
                playlistID: "playlist-1", itemIDs: ["item-1"], userID: "user-1"
            )
            XCTFail("Expected .notPermitted")
        } catch JellyfinAPIError.notPermitted {
            // expected
        } catch {
            XCTFail("Expected .notPermitted, got \(error)")
        }
    }

    func test_createPlaylist_postsNameIdsAndUserIdAndDecodesTheNewID() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistCreationResult(id: "playlist-new")
            )
        }

        let result = try await client.createPlaylist(
            name: "Weeknights", itemIDs: ["item-1"], userID: "user-1", isPublic: false
        )

        XCTAssertEqual(result.id, "playlist-new")
        let request = MockURLProtocol.lastRequest
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.url?.path, "/Playlists")
        let body = try XCTUnwrap(request?.capturedHTTPBody)
        let decoded = try JellyfinJSON.decoder.decode(CreatePlaylistRequest.self, from: body)
        XCTAssertEqual(decoded.name, "Weeknights")
        XCTAssertEqual(decoded.ids, ["item-1"])
        XCTAssertEqual(decoded.userId, "user-1")
    }

    /// The one field that must never be omitted: Jellyfin's
    /// `CreatePlaylistDto.IsPublic` initializes to `true` server-side, so a
    /// body missing it publishes the playlist to every user on the server.
    /// Asserted against the raw JSON, not the round-tripped struct, since a
    /// decode would happily supply a default for an absent key.
    func test_createPlaylist_alwaysSendsIsPublicEvenWhenFalse() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistCreationResult(id: "playlist-new")
            )
        }

        _ = try await client.createPlaylist(
            name: "Private", itemIDs: ["item-1"], userID: "user-1", isPublic: false
        )

        let body = try XCTUnwrap(MockURLProtocol.lastRequest?.capturedHTTPBody)
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        XCTAssertEqual(json["IsPublic"] as? Bool, false, "IsPublic was \(json["IsPublic"] ?? "absent")")
    }

    func test_createPlaylist_sendsIsPublicTrueWhenAsked() async throws {
        let client = makeClient(accessToken: "tok")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(
                for: request, value: PlaylistCreationResult(id: "playlist-new")
            )
        }

        _ = try await client.createPlaylist(
            name: "Shared", itemIDs: ["item-1"], userID: "user-1", isPublic: true
        )

        let body = try XCTUnwrap(MockURLProtocol.lastRequest?.capturedHTTPBody)
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        XCTAssertEqual(json["IsPublic"] as? Bool, true)
    }

    // MARK: Genres & Studios (Home's dynamic rail discovery)

    func test_genres_requestsExpectedPathAndScopesByIncludeItemTypes() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        let action = BaseItemDto(id: "genre-1", name: "Action", type: .unknown)
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.url?.path, "/Genres")
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [action], totalRecordCount: 1))
        }

        let result = try await client.genres(userID: "user-1", includeItemTypes: ["Movie"])
        XCTAssertEqual(result.items.map(\.name), ["Action"])
        XCTAssertEqual(capturedQuery["userId"], "user-1")
        XCTAssertEqual(capturedQuery["IncludeItemTypes"], "Movie")
    }

    func test_studios_requestsExpectedPathAndScopesByIncludeItemTypes() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        let hbo = BaseItemDto(id: "studio-1", name: "HBO", type: .unknown)
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.url?.path, "/Studios")
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [hbo], totalRecordCount: 1))
        }

        let result = try await client.studios(userID: "user-1", includeItemTypes: ["Series"])
        XCTAssertEqual(result.items.map(\.name), ["HBO"])
        XCTAssertEqual(capturedQuery["userId"], "user-1")
        XCTAssertEqual(capturedQuery["IncludeItemTypes"], "Series")
    }

    func test_years_requestsExpectedPathAndScopesByIncludeItemTypes() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        let year = BaseItemDto(id: "year-1994", name: "1994", type: .unknown)
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.url?.path, "/Years")
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [year], totalRecordCount: 1))
        }

        let result = try await client.years(userID: "user-1", includeItemTypes: ["Movie"])
        XCTAssertEqual(result.items.map(\.name), ["1994"])
        XCTAssertEqual(capturedQuery["userId"], "user-1")
        XCTAssertEqual(capturedQuery["IncludeItemTypes"], "Movie")
        XCTAssertEqual(capturedQuery["Recursive"], "true")
    }

    func test_items_sendsYearsCommaDelimited() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.items(userID: "user-1", years: [1990, 1991])
        XCTAssertEqual(capturedQuery["Years"], "1990,1991")
    }

    func test_persons_requestsExpectedPathAndScopesByPersonTypes() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        let tomHanks = BaseItemDto(id: "person-1", name: "Tom Hanks", type: .unknown)
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            XCTAssertEqual(request.url?.path, "/Persons")
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [tomHanks], totalRecordCount: 1))
        }

        let result = try await client.persons(userID: "user-1", personTypes: ["Actor"])
        XCTAssertEqual(result.items.map(\.name), ["Tom Hanks"])
        XCTAssertEqual(capturedQuery["userId"], "user-1")
        XCTAssertEqual(capturedQuery["personTypes"], "Actor")
    }

    /// `limit` is what keeps Home's actor/director discovery from fetching
    /// a library's entire cast/crew corpus (unlike genres/studios, which
    /// have no equivalent param since their counts are naturally small) —
    /// worth its own check that it's actually wired through, since it
    /// defaults to `nil`/omitted for other callers of this same method.
    func test_persons_appliesLimitWhenProvided() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedQuery: [String: String] = [:]
        MockURLProtocol.requestHandler = { request in
            capturedQuery = request.queryDictionary
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.persons(userID: "user-1", personTypes: ["Actor"], limit: 200)
        XCTAssertEqual(capturedQuery["Limit"], "200")
    }

    // MARK: collectionsContaining — exercises the fan-out/task-group logic

    func test_collectionsContaining_returnsOnlyBoxSetsThatContainTheItem() async throws {
        let client = makeClient(accessToken: "tok")
        let matchingBoxSet = BaseItemDto(id: "boxset-yes", name: "Matches", type: .boxSet)
        let otherBoxSet = BaseItemDto(id: "boxset-no", name: "Doesn't match", type: .boxSet)
        let targetItem = BaseItemDto(id: "item-1", name: "Arrival", type: .movie)

        MockURLProtocol.requestHandler = { request in
            let query = request.queryDictionary
            if query["IncludeItemTypes"] == "BoxSet" {
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: BaseItemDtoQueryResult(items: [matchingBoxSet, otherBoxSet], totalRecordCount: 2)
                )
            }
            // Per-BoxSet membership lookup, keyed by ParentId.
            let children = query["ParentId"] == "boxset-yes" ? [targetItem] : []
            return try MockURLProtocol.encodedJSONResponse(
                for: request,
                value: BaseItemDtoQueryResult(items: children, totalRecordCount: children.count)
            )
        }

        let matches = try await client.collectionsContaining(itemID: "item-1", userID: "user-1")
        XCTAssertEqual(matches.map(\.id), ["boxset-yes"])
    }

    func test_collectionsContaining_noBoxSetsAtAll_skipsMembershipLookupsAndReturnsEmpty() async throws {
        let client = makeClient(accessToken: "tok")
        var requestCount = 0
        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        let matches = try await client.collectionsContaining(itemID: "item-1", userID: "user-1")
        XCTAssertEqual(matches, [])
        XCTAssertEqual(requestCount, 1, "Should short-circuit after the empty BoxSet lookup instead of firing per-BoxSet requests")
    }

    /// Each per-BoxSet membership check only needs `id` to decide a match —
    /// none of `defaultFields`' heavier payload (Overview/Genres/Studios/
    /// ...), which used to be fetched and immediately discarded for every
    /// item in every collection.
    func test_collectionsContaining_membershipLookupOmitsFieldsParam() async throws {
        let client = makeClient(accessToken: "tok")
        let boxSet = BaseItemDto(id: "boxset-1", name: "A Collection", type: .boxSet)
        nonisolated(unsafe) var membershipLookupQuery: [String: String]?

        MockURLProtocol.requestHandler = { request in
            let query = request.queryDictionary
            if query["IncludeItemTypes"] == "BoxSet" {
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [boxSet], totalRecordCount: 1)
                )
            }
            membershipLookupQuery = query
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.collectionsContaining(itemID: "item-1", userID: "user-1")
        XCTAssertNil(membershipLookupQuery?["Fields"])
    }

    /// A single BoxSet's membership check hiccupping (a transport error,
    /// standing in for anything from a dropped connection to a slow one
    /// among many in flight) shouldn't fail the *entire* call — every other
    /// BoxSet's own check should still run and still count, and the failed
    /// one should just read as "not a match" rather than aborting
    /// everything. This is what `load()` (`AssetDetailViewModel`) relies on
    /// to keep a single flaky collection check from blanking the whole
    /// detail page.
    func test_collectionsContaining_oneFailingMembershipLookup_stillReturnsTheOthers() async throws {
        let client = makeClient(accessToken: "tok")
        let failingBoxSet = BaseItemDto(id: "boxset-fails", name: "Flaky", type: .boxSet)
        let matchingBoxSet = BaseItemDto(id: "boxset-matches", name: "Fine", type: .boxSet)
        let targetItem = BaseItemDto(id: "item-1", name: "Arrival", type: .movie)

        MockURLProtocol.requestHandler = { request in
            let query = request.queryDictionary
            if query["IncludeItemTypes"] == "BoxSet" {
                return try MockURLProtocol.encodedJSONResponse(
                    for: request,
                    value: BaseItemDtoQueryResult(items: [failingBoxSet, matchingBoxSet], totalRecordCount: 2)
                )
            }
            if query["ParentId"] == "boxset-fails" {
                throw URLError(.networkConnectionLost)
            }
            let children = query["ParentId"] == "boxset-matches" ? [targetItem] : []
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: BaseItemDtoQueryResult(items: children, totalRecordCount: children.count)
            )
        }

        let matches = try await client.collectionsContaining(itemID: "item-1", userID: "user-1")
        XCTAssertEqual(matches.map(\.id), ["boxset-matches"])
    }

    // MARK: nextEpisode — unlike nextUp(userID:seriesID:), works regardless of watched state

    func test_nextEpisode_sameSeason_returnsFollowingIndexNumber() async throws {
        let client = makeClient(accessToken: "tok")
        let episodes = [
            BaseItemDto(id: "ep-1", name: "One", type: .episode, indexNumber: 1),
            BaseItemDto(id: "ep-2", name: "Two", type: .episode, indexNumber: 2),
            BaseItemDto(id: "ep-3", name: "Three", type: .episode, indexNumber: 3)
        ]
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/Shows/series-1/Episodes")
            XCTAssertEqual(request.queryDictionary["seasonId"], "season-1")
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: BaseItemDtoQueryResult(items: episodes, totalRecordCount: episodes.count)
            )
        }

        let next = try await client.nextEpisode(currentEpisodeID: "ep-1", seriesID: "series-1", seasonID: "season-1", userID: "user-1")
        XCTAssertEqual(next?.id, "ep-2")
    }

    func test_nextEpisode_lastInSeason_crossesToFirstEpisodeOfNextSeason() async throws {
        let client = makeClient(accessToken: "tok")
        let season1Episodes = [BaseItemDto(id: "ep-1", name: "One", type: .episode, indexNumber: 1)]
        let season2Episodes = [
            BaseItemDto(id: "ep-2-1", name: "Two One", type: .episode, indexNumber: 1),
            BaseItemDto(id: "ep-2-2", name: "Two Two", type: .episode, indexNumber: 2)
        ]
        let seasons = [
            BaseItemDto(id: "season-1", name: "Season 1", type: .season, indexNumber: 1),
            BaseItemDto(id: "season-2", name: "Season 2", type: .season, indexNumber: 2)
        ]
        MockURLProtocol.requestHandler = { request in
            switch (request.url?.path, request.queryDictionary["seasonId"]) {
            case ("/Shows/series-1/Episodes", "season-1"):
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: season1Episodes, totalRecordCount: season1Episodes.count)
                )
            case ("/Shows/series-1/Episodes", "season-2"):
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: season2Episodes, totalRecordCount: season2Episodes.count)
                )
            case ("/Shows/series-1/Seasons", _):
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: seasons.count)
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                throw MockURLProtocol.UnhandledRequest()
            }
        }

        let next = try await client.nextEpisode(currentEpisodeID: "ep-1", seriesID: "series-1", seasonID: "season-1", userID: "user-1")
        XCTAssertEqual(next?.id, "ep-2-1")
    }

    func test_nextEpisode_lastEpisodeOfSeries_returnsNil() async throws {
        let client = makeClient(accessToken: "tok")
        let onlySeasonEpisodes = [BaseItemDto(id: "ep-1", name: "One", type: .episode, indexNumber: 1)]
        let onlySeason = [BaseItemDto(id: "season-1", name: "Season 1", type: .season, indexNumber: 1)]
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Shows/series-1/Episodes":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: onlySeasonEpisodes, totalRecordCount: onlySeasonEpisodes.count)
                )
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: onlySeason, totalRecordCount: onlySeason.count)
                )
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                throw MockURLProtocol.UnhandledRequest()
            }
        }

        let next = try await client.nextEpisode(currentEpisodeID: "ep-1", seriesID: "series-1", seasonID: "season-1", userID: "user-1")
        XCTAssertNil(next)
    }

    // MARK: episodes(seriesID:seasonID:userID:fields:)

    /// No `fields:` argument falls back to the same lighter `Fields` value
    /// every other unqualified browsing call uses — `AssetDetailViewModel`'s
    /// own two callers only need a quick episode lookup, not `People`.
    func test_episodes_omittedFields_usesDefaultFieldsValue() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedFields: String?
        MockURLProtocol.requestHandler = { request in
            capturedFields = request.queryDictionary["Fields"]
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.episodes(seriesID: "series-1", seasonID: "season-1", userID: "user-1")

        XCTAssertEqual(capturedFields, "Overview,Genres,Studios,PrimaryImageAspectRatio,BasicSyncInfo")
    }

    /// `SeasonEpisodeList` passes `JellyfinAPIClient.detailFields` explicitly
    /// — the fix for episode downloads' offline Cast & Crew tab silently
    /// having nothing to show (see that call site's doc comment): without
    /// `People` in this request, `DownloadManager.enqueue`'s
    /// `metadata.people` had nothing to read.
    func test_episodes_explicitFields_sendsThemVerbatim() async throws {
        let client = makeClient(accessToken: "tok")
        var capturedFields: String?
        MockURLProtocol.requestHandler = { request in
            capturedFields = request.queryDictionary["Fields"]
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        _ = try await client.episodes(seriesID: "series-1", seasonID: "season-1", userID: "user-1", fields: JellyfinAPIClient.detailFields)

        XCTAssertEqual(capturedFields, JellyfinAPIClient.detailFields)
        XCTAssertTrue(capturedFields?.contains("People") ?? false)
    }
}

/// Thread-safe request counter — `MockURLProtocol.requestHandler` runs on
/// whatever background queue the URL Loading System chooses, and the 401
/// coalescing test above deliberately issues concurrent requests, so a
/// plain `var` isn't safe here. Same shape as `RemoteImageLoaderTests`'
/// own private `RequestCounter` — duplicated rather than shared since
/// Swift's top-level `private` scopes it to that file.
private final class RequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

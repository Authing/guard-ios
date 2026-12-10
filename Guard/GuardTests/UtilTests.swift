//
//  UtilTests.swift
//  GuardTests
//
//  Created by Lance Mao on 2022/3/7.
//

import XCTest
import UIKit
import Guard

class UtilTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testComputePasswordSecurityLevel() throws {
        XCTAssert(Util.computePasswordSecurityLevel(password: "a") == .weak)
        XCTAssert(Util.computePasswordSecurityLevel(password: "helloworld123") == .medium)
        XCTAssert(Util.computePasswordSecurityLevel(password: "helloworld123!") == .strong)
    }
    
    func testIsIp() throws {
        XCTAssert(Util.isIp("192.168.1.1") == true)
        XCTAssert(Util.isIp("authing.cn") == false)
        XCTAssert(Util.isIp("192.168.1.2.3") == false)
    }

    @available(iOS 13.0, *)
    @MainActor
    func testDefaultLoginButtonStaysReachableInShortWindows() async throws {
        let previousConfig = Authing.sConfig
        let previousHost = Authing.getHost()
        Authing.sConfig = nil
        Authing.setHost(host: LoginFixtureProtocol.host)
        XCTAssertTrue(URLProtocol.registerClass(LoginFixtureProtocol.self))

        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 800))
        }
        defer {
            window.isHidden = true
            window.rootViewController = nil
            Authing.sConfig = previousConfig
            Authing.setHost(host: previousHost)
            URLProtocol.unregisterClass(LoginFixtureProtocol.self)
        }

        let config = Config(appId: "guard-layout-test")
        let configLoaded = expectation(description: "The local login configuration is loaded")
        config.getConfig { loadedConfig in
            XCTAssertEqual(loadedConfig?.appRobotVerify, "always_enable")
            configLoaded.fulfill()
        }
        await fulfillment(of: [configLoaded], timeout: 8)

        let flow = AuthFlow()
        flow.config = config
        let appearance = AuthFlowUIConfig()
        appearance.contentMode = .center
        flow.UIConfig = appearance
        let login = IndexAuthViewController(nibName: "AuthingLogin", bundle: Bundle(for: AuthViewController.self))
        login.authFlow = flow

        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        host.addChild(login)
        let loginView = try XCTUnwrap(login.view)
        host.view.addSubview(loginView)
        login.didMove(toParent: host)
        XCTAssertTrue(loginView.window === window)
        await waitForLoginUpdates()

        let scrollView = try XCTUnwrap(loginView.subviews.first { $0 is UIScrollView } as? UIScrollView)
        let button: LoginButton = try XCTUnwrap(Util.findView(loginView, viewClass: LoginButton.self))
        let captchaField: GraphValidateCodeTextField = try XCTUnwrap(Util.findView(loginView, viewClass: GraphValidateCodeTextField.self))
        let captchaImage: GraphValidateCode = try XCTUnwrap(Util.findView(loginView, viewClass: GraphValidateCode.self))
        let social: SocialLoginListView = try XCTUnwrap(Util.findView(loginView, viewClass: SocialLoginListView.self))
        let title: AppName = try XCTUnwrap(Util.findView(loginView, viewClass: AppName.self))

        let compatibilitySize = CGSize(width: 374, height: 665)
        for size in [compatibilitySize, CGSize(width: 320, height: 430)] {
            loginView.frame = CGRect(origin: .zero, size: size)
            loginView.setNeedsLayout()
            loginView.layoutIfNeeded()
            scrollView.setContentOffset(.zero, animated: false)

            let buttonFrame = button.convert(button.bounds, to: scrollView)
            let captchaFieldFrame = captchaField.convert(captchaField.bounds, to: scrollView)
            let captchaImageFrame = captchaImage.convert(captchaImage.bounds, to: scrollView)
            let captchaFrame = captchaFieldFrame.union(captchaImageFrame)
            let socialFrame = social.convert(social.bounds, to: scrollView)
            XCTAssertFalse(buttonFrame.isEmpty)
            XCTAssertFalse(captchaFieldFrame.isEmpty)
            XCTAssertFalse(captchaImageFrame.isEmpty)
            XCTAssertLessThanOrEqual(captchaFrame.maxY, buttonFrame.minY)
            XCTAssertLessThanOrEqual(buttonFrame.maxY, socialFrame.minY)
            XCTAssertEqual(title.convert(title.bounds, to: scrollView).midX, scrollView.bounds.midX, accuracy: 1)

            let formEnd = captchaFrame.union(buttonFrame)
            if size == compatibilitySize {
                XCTAssertTrue(scrollView.bounds.contains(formEnd))
            }
            scrollView.scrollRectToVisible(formEnd, animated: false)
            scrollView.layoutIfNeeded()
            let viewport = scrollView.bounds.insetBy(dx: -0.5, dy: -0.5)
            XCTAssertTrue(viewport.contains(buttonFrame), "Button \(buttonFrame) outside viewport \(viewport)")

            let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: loginView)
            let hit = loginView.hitTest(center, with: nil)
            XCTAssertTrue(hit === button || hit?.isDescendant(of: button) == true)
        }
        XCTAssertGreaterThan(scrollView.contentSize.height, scrollView.bounds.height)
        XCTAssertGreaterThan(scrollView.contentOffset.y, 0)

        XCTAssertTrue(button.isEnabled)
        XCTAssertFalse(button.actions(forTarget: button, forControlEvent: .touchUpInside)?.isEmpty ?? true)
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

    @available(iOS 13.0, *)
    @MainActor
    private func waitForLoginUpdates() async {
        await withCheckedContinuation { continuation in
            // Configuration and click callbacks queue their layout or validation updates in turn.
            DispatchQueue.main.async {
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }
}

private final class LoginFixtureProtocol: URLProtocol {
    static let host = "guard-layout.invalid"

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "console.\(host)" || request.url?.host == host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, url.path.hasSuffix("/public-config"),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        let data = Data("""
            {
                "name": "Guard Layout Test",
                "loginTabs": {"list": ["password"], "default": "password"},
                "passwordTabConfig": {"validLoginMethods": ["username-password"]},
                "appRobotVerify": "always_enable",
                "registerDisabled": true,
                "ecConnections": [{"type": "apple"}]
            }
            """.utf8)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

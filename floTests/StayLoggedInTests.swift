//
//  StayLoggedInTests.swift
//  floTests
//
//  Storage behind "stay logged in" (fix/stay-logged-in): the server URL and username
//  copied to the Keychain survive a reinstall, and saving the password is opt-out.
//

@testable import flo
import XCTest

final class StayLoggedInTests: XCTestCase {
  private var savedURL: String?
  private var savedName: String?
  private var savedOptOut: Any?

  override func setUpWithError() throws {
    savedURL = try KeychainManager.getServerURL()
    savedName = try KeychainManager.getUsername()
    savedOptOut = UserDefaults.standard.object(forKey: UserDefaultsKeys.saveLoginOptOut)
  }

  override func tearDownWithError() throws {
    try KeychainManager.setServerURL(newValue: savedURL ?? "")
    try KeychainManager.setUsername(newValue: savedName ?? "")
    if let savedOptOut {
      UserDefaults.standard.set(savedOptOut, forKey: UserDefaultsKeys.saveLoginOptOut)
    } else {
      UserDefaults.standard.removeObject(forKey: UserDefaultsKeys.saveLoginOptOut)
    }
  }

  func testServerURLAndUsernameRoundTripThroughTheKeychain() throws {
    try KeychainManager.setServerURL(newValue: "http://navidrome.test:4533")
    try KeychainManager.setUsername(newValue: "listener")
    XCTAssertEqual(try KeychainManager.getServerURL(), "http://navidrome.test:4533")
    XCTAssertEqual(try KeychainManager.getUsername(), "listener")
  }

  func testSavingThePasswordIsOnUnlessTheUserOptsOut() {
    UserDefaults.standard.removeObject(forKey: UserDefaultsKeys.saveLoginOptOut)
    XCTAssertFalse(UserDefaultsManager.saveLoginOptOut)
    UserDefaultsManager.saveLoginOptOut = true
    XCTAssertTrue(UserDefaultsManager.saveLoginOptOut)
  }
}

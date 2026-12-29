class Swiftkey < Formula
  desc "Hackable launcher for macOS"
  homepage "https://swiftkey.app"
  url "https://github.com/amebalabs/SwiftKey/releases/download/v1.5.0/SwiftKey-1.5.0.zip"
  sha256 "3db93189f773c5c295091393d0d67bfad981c408b961a98d4061041ccd8eb349"
  version "1.5.0"
  
  depends_on macos: ">= :sequoia"
  
  app "SwiftKey.app"
  
  zap trash: [
    "~/Library/Application Support/SwiftKey",
    "~/Library/Caches/com.ameba.SwiftKey",
    "~/Library/Preferences/com.ameba.SwiftKey.plist",
  ]
  
  def caveats
    <<~EOS
      SwiftKey has been installed to:
        #{appdir}/SwiftKey.app
    EOS
  end
end
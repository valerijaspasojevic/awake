# Homebrew cask for Awake. It lives in the tap repo valerijaspasojevic/homebrew-tap as Casks/awake.rb.
# On each release: set version, and sha256 to the value `./build.sh --zip` prints.
cask "awake" do
  version "1.6.0"
  sha256 "86b715cded0639f372995386dd75e2aaf50aed8206c2eeb145bdca39c67bb6aa"

  url "https://github.com/valerijaspasojevic/awake/releases/download/v#{version}/Awake.zip"
  name "Awake"
  desc "Keeps the computer awake while AI agents work, with sessions and usage limits"
  homepage "https://github.com/valerijaspasojevic/awake"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :ventura

  app "Awake.app"
  binary "#{appdir}/Awake.app/Contents/MacOS/Awake", target: "awake"

  uninstall quit: "io.github.valerijaspasojevic.awake"

  zap delete: "/etc/sudoers.d/awake",
      trash:  [
        "~/Library/Application Support/Awake",
        "~/Library/Preferences/io.github.valerijaspasojevic.awake.plist",
      ]

  caveats <<~EOS
    Awake is free and not notarized by Apple. The first time you open it, macOS says it
    "could not verify" the app: click Done, then System Settings → Privacy & Security →
    Open Anyway. You only do this once.
  EOS
end

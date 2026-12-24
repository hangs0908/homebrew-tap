cask "sirchr" do
  version "1.0"
  sha256 "6287226affa63c7f44836e10ea9ab8794e55b4b9cbf5557e2c68e051cf3aa9f7"

  url "https://github.com/hangs0908/sirchr/releases/download/v#{version}/sirchr-#{version}.zip"
  name "sirchr"
  desc "Menu bar app for searching apps, system settings, and clipboard history"
  homepage "https://github.com/hangs0908/sirchr"

  auto_updates true
  depends_on macos: ">= :ventura"
  depends_on arch: :arm64

  app "sirchr.app"
end

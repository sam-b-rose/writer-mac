cask "writer" do
  version "0.4.0"
  sha256 "ea3e01cfab731ac8cca7321736d5f578693d90007b337cb26c597d5b886c81a5"

  url "https://github.com/sam-b-rose/writer-mac/releases/download/v#{version}/Writer-#{version}.zip"
  name "Writer"
  desc "Markdown writing app"
  homepage "https://github.com/sam-b-rose/writer-mac"

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Writer.app"

  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Writer.app"]
  end

  zap trash: [
    "~/Library/Preferences/io.github.sam-b-rose.writer.plist",
    "~/Library/Application Support/Writer",
  ]
end

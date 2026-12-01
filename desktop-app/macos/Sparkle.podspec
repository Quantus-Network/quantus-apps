# Sparkle 2.10.1 from its GitHub release, checked against the release's
# sha256: CocoaPods' trunk stops at Sparkle 2.9.6. The Podfile takes it only
# for the Developer ID (DMG) build. Otherwise as Sparkle's own podspec.
Pod::Spec.new do |s|
  s.name = 'Sparkle'
  s.version = '2.10.1'
  s.summary = 'A software update framework for macOS'
  s.homepage = 'https://sparkle-project.org'
  s.license = { :type => 'MIT', :file => 'LICENSE' }
  s.authors = { 'Sparkle Project' => 'https://sparkle-project.org' }
  s.platform = :osx, '10.13'
  s.source = {
    :http => "https://github.com/sparkle-project/Sparkle/releases/download/#{s.version}/Sparkle-#{s.version}.tar.xz",
    :sha256 => '1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27',
  }
  s.source_files = 'Sparkle.framework/Versions/B/Headers/*.h'
  s.preserve_paths = ['bin/*', 'Symbols']
  s.public_header_files = 'Sparkle.framework/Versions/B/Headers/*.h'
  s.vendored_frameworks = 'Sparkle.framework'
  s.xcconfig = {
    'FRAMEWORK_SEARCH_PATHS' => '"${PODS_ROOT}/Sparkle"',
    'LD_RUNPATH_SEARCH_PATHS' => '@loader_path/../Frameworks',
  }
  s.requires_arc = true
end

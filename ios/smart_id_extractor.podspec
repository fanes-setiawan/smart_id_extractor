#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint smart_id_extractor.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'smart_id_extractor'
  s.version          = '0.0.1'
  s.summary          = 'A Flutter plugin for document extraction and validation.'
  s.description      = <<-DESC
A Flutter plugin for document extraction and validation.
                       DESC
  s.homepage         = 'https://github.com/fanes-setiawan/smart_id_extractor'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }
  s.source           = { :path => '.' }
  s.source_files = 'smart_id_extractor/Sources/smart_id_extractor/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '12.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end


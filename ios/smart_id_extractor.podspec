#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint smart_id_extractor.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'smart_id_extractor'
  s.version          = '1.3.2'
  s.summary          = 'On-device OCR and validation plugin for Indonesian KTP, SIM, Kartu Keluarga, Surat Sehat, and Passports.'
  s.description      = <<-DESC
On-device OCR, OCR-free visual card detection, orientation correction, and field validation for Indonesian ID documents and Passport MRZ.
                       DESC
  s.homepage         = 'https://github.com/fanes-setiawan/smart_id_extractor'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'fanes-setiawan' => 'fanessetiawan.1401@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files = 'smart_id_extractor/Sources/smart_id_extractor/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '15.5'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end


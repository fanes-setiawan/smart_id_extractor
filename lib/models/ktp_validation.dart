import 'package:equatable/equatable.dart';

/// Optional identity cross-validation and strict readability constraints for e-KTP scanning.
class KtpValidationOptions extends Equatable {
  /// Expected 16-digit NIK that the scanned KTP must match (optional).
  final String? expectedNik;

  /// Expected full name that the scanned KTP must match (optional).
  final String? expectedName;

  /// Whether to enforce strict field readability across core e-KTP fields
  /// (NIK, Nama, Tempat/Tgl Lahir, Jenis Kelamin, Alamat, RT/RW, Kel/Desa,
  /// Kecamatan, Provinsi/Kabupaten, and minimum bottom-section readability).
  final bool strictReadability;

  /// Minimum acceptable extraction confidence score (`0.0` to `1.0`) when
  /// [strictReadability] is enabled.
  final double minConfidenceScore;

  const KtpValidationOptions({
    this.expectedNik,
    this.expectedName,
    this.strictReadability = true,
    this.minConfidenceScore = 0.80,
  });

  @override
  List<Object?> get props => [
        expectedNik,
        expectedName,
        strictReadability,
        minConfidenceScore,
      ];
}

/// Result of validating e-KTP readability and optional identity constraints.
class KtpReadabilityResult extends Equatable {
  /// True when the KTP image is clearly readable and satisfies all constraints.
  final bool isValid;

  /// Concise, user-friendly Indonesian feedback message when [isValid] is false.
  final String? errorMessage;

  /// Human-readable labels of core fields that could not be read clearly.
  final List<String> unreadableFields;

  /// Confidence score from the evaluated [KtpModel].
  final double confidenceScore;

  const KtpReadabilityResult({
    required this.isValid,
    this.errorMessage,
    this.unreadableFields = const [],
    this.confidenceScore = 0.0,
  });

  @override
  List<Object?> get props => [
        isValid,
        errorMessage,
        unreadableFields,
        confidenceScore,
      ];
}

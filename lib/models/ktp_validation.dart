import 'package:equatable/equatable.dart';

/// Optional identity cross-validation constraints for e-KTP scanning.
class KtpValidationOptions extends Equatable {
  /// Expected 16-digit NIK that the scanned KTP must match (optional).
  final String? expectedNik;

  /// Expected full name that the scanned KTP must match (optional).
  final String? expectedName;

  const KtpValidationOptions({
    this.expectedNik,
    this.expectedName,
  });

  @override
  List<Object?> get props => [expectedNik, expectedName];
}

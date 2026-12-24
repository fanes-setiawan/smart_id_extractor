import 'package:equatable/equatable.dart';

class KtpModel extends Equatable {
  final String? nik;
  final String? name;
  final String? birthDay;
  final String? placeBirth;
  final String? gender;
  final String? address;
  final String? rt;
  final String? rw;
  final String? subDistrict;
  final String? district;
  final String? province;
  final String? city;
  final String? religion;
  final String? marital;
  final String? occupation;
  final String? nationality;
  final String? validUntil;
  final String? bloodType;
  final String? rawText;
  final double confidenceScore;
  final double pipelineConfidence;
  final double textConfidence;
  final double fieldValidationConfidence;
  final double addressMatchConfidence;
  final Map<String, double> fieldConfidences;
  final List<String> fieldsNeedingVerification;
  final bool isStructurallyValid;
  final bool isDukcapilReady;
  final List<String> validationNotes;

  const KtpModel({
    this.nik,
    this.name,
    this.birthDay,
    this.placeBirth,
    this.gender,
    this.address,
    this.rt,
    this.rw,
    this.subDistrict,
    this.district,
    this.province,
    this.city,
    this.religion,
    this.marital,
    this.occupation,
    this.nationality,
    this.validUntil,
    this.bloodType,
    this.rawText,
    this.confidenceScore = 0.0,
    this.pipelineConfidence = 0.0,
    this.textConfidence = 0.0,
    this.fieldValidationConfidence = 0.0,
    this.addressMatchConfidence = 0.0,
    this.fieldConfidences = const {},
    this.fieldsNeedingVerification = const [],
    this.isStructurallyValid = false,
    this.isDukcapilReady = false,
    this.validationNotes = const [],
  });

  @override
  List<Object?> get props => [
        nik,
        name,
        birthDay,
        placeBirth,
        gender,
        address,
        rt,
        rw,
        subDistrict,
        district,
        province,
        city,
        religion,
        marital,
        occupation,
        nationality,
        validUntil,
        bloodType,
        rawText,
        confidenceScore,
        pipelineConfidence,
        textConfidence,
        fieldValidationConfidence,
        addressMatchConfidence,
        fieldConfidences,
        fieldsNeedingVerification,
        isStructurallyValid,
        isDukcapilReady,
        validationNotes,
      ];
}

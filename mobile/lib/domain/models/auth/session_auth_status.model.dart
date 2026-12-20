class SessionAuthStatus {
  final bool hasPassword;
  final bool hasPinCode;
  final bool isElevated;

  const SessionAuthStatus({required this.hasPassword, required this.hasPinCode, required this.isElevated});
}

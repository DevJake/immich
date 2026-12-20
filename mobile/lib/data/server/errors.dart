sealed class ImmichErrors {
  const ImmichErrors();
}

class NoResponseDtoError extends ImmichErrors implements Exception {
  const NoResponseDtoError();

  @override
  String toString() => "Response Dto is null";
}

/// Gemelo web de `sms_autofill`: en el navegador no hay lectura de SMS,
/// así que todo es "no-op". El registro de clientes ya no usa código.
class SmsAutoFill {
  Future<String> get getAppSignature async => '';
}

mixin CodeAutoFill {
  String? code;
  void listenForCode({String? smsCodeRegexPattern}) {}
  Future<void> cancel() async {}
  Future<void> unregisterListener() async {}
  void codeUpdated();
}

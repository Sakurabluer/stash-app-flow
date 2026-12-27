/// 将异常转换为适合界面展示的中文友好提示。
///
/// [StashApiException] 与其他自定义异常本身已携带中文文案，直接使用；
/// 仅去除 Dart 内置异常常见的英文前缀，避免把 `Bad state:` 等内部前缀
/// 暴露给用户。不包含堆栈、请求头或服务器凭据。
String friendlyError(Object? error) {
  if (error == null) return '发生未知错误';
  var text = error.toString().trim();
  for (final prefix in const [
    'Bad state: ',
    'Exception: ',
    'StateError: ',
    'FormatException: ',
    'ArgumentError: ',
  ]) {
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
      break;
    }
  }
  if (text.isEmpty) return '发生未知错误';
  return text;
}

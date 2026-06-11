import 'dart:convert';

/// Helpers for serialising and deserialising data across cache, queue,
/// and sync boundaries.
class SerializationHelper {
  const SerializationHelper._();

  /// Safely encodes [data] to a JSON string.
  ///
  /// Returns `'{}'` on failure rather than throwing.
  static String toJson(Map<String, dynamic> data) {
    try {
      return jsonEncode(data);
    } catch (_) {
      return '{}';
    }
  }

  /// Safely decodes a JSON string to a [Map].
  ///
  /// Returns `{}` on failure rather than throwing.
  static Map<String, dynamic> fromJson(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map<String, dynamic>) return decoded;
      return {};
    } catch (_) {
      return {};
    }
  }

  /// Encodes a list of records to a JSON array string.
  static String listToJson(List<Map<String, dynamic>> data) {
    try {
      return jsonEncode(data);
    } catch (_) {
      return '[]';
    }
  }

  /// Decodes a JSON array string to a list of records.
  static List<Map<String, dynamic>> listFromJson(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        return decoded.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Deep-copies a map (one level deep — does not recurse into nested maps).
  static Map<String, dynamic> shallowCopy(Map<String, dynamic> map) =>
      Map<String, dynamic>.from(map);

  /// Merges [overrides] into a copy of [base].
  static Map<String, dynamic> merge(
    Map<String, dynamic> base,
    Map<String, dynamic> overrides,
  ) =>
      {...base, ...overrides};

  /// Returns `true` if [json] is a valid JSON object string.
  static bool isValidJson(String json) {
    try {
      jsonDecode(json);
      return true;
    } catch (_) {
      return false;
    }
  }
}

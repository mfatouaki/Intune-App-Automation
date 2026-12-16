using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Management.Automation;
using System.Security.Cryptography;
using System.Text;

namespace IntuneAppAutomation {
    // Operates on JSON-shaped metadata only; no deserialization or code execution.
    public static class MetadataClone {
        public static object Copy(object value) { return CopyValue(value, 0); }
        private static object Unwrap(object value) {
            PSObject wrapped = value as PSObject;
            return wrapped != null && !(wrapped.BaseObject is PSCustomObject) ? wrapped.BaseObject : value;
        }
        private static SortedDictionary<string, object> Properties(object value) {
            var properties = new SortedDictionary<string, object>(StringComparer.Ordinal);
            IDictionary map = value as IDictionary;
            if (map != null) {
                foreach (DictionaryEntry item in map) properties.Add(Convert.ToString(item.Key, CultureInfo.InvariantCulture), item.Value);
                return properties;
            }
            PSObject wrapped = value as PSObject;
            if (wrapped != null && wrapped.BaseObject is PSCustomObject) {
                foreach (PSPropertyInfo item in wrapped.Properties) properties.Add(item.Name, item.Value);
                return properties;
            }
            return null;
        }
        private static bool Scalar(object value) {
            return value == null || value is string || value is bool || value is char ||
                value is DateTime || value is Guid || value is Version ||
                (value != null && (value.GetType().IsPrimitive || value is decimal));
        }
        private static object CopyValue(object value, int depth) {
            if (depth > 40) throw new InvalidDataException("Metadata nesting exceeds 40 levels.");
            value = Unwrap(value);
            if (Scalar(value)) return value;
            var properties = Properties(value);
            if (properties != null) {
                var result = new PSObject();
                foreach (var item in properties) result.Properties.Add(new PSNoteProperty(item.Key, CopyValue(item.Value, depth + 1)));
                return result;
            }
            IList list = value as IList;
            if (list != null) {
                object[] result = new object[list.Count];
                for (int i = 0; i < list.Count; i++) result[i] = CopyValue(list[i], depth + 1);
                return result;
            }
            throw new InvalidDataException("Only JSON-shaped metadata can be copied.");
        }
        public static string Key(object value, bool settingsOnly) {
            using (var memory = new MemoryStream())
            using (var writer = new BinaryWriter(memory, Encoding.UTF8)) {
                WriteValue(writer, value, 0, settingsOnly, false);
                writer.Flush();
                using (var hash = SHA256.Create()) return BitConverter.ToString(hash.ComputeHash(memory.ToArray())).Replace("-", "").ToLowerInvariant();
            }
        }
        private static void WriteValue(BinaryWriter writer, object value, int depth, bool settingsOnly, bool catalogue) {
            if (depth > 40) throw new InvalidDataException("Metadata nesting exceeds 40 levels.");
            value = Unwrap(value);
            if (value == null) { writer.Write((byte)0); return; }
            if (value is string || value is char) { writer.Write((byte)1); writer.Write(Convert.ToString(value, CultureInfo.InvariantCulture)); return; }
            if (value is bool) { writer.Write((byte)2); writer.Write((bool)value); return; }
            if (Scalar(value)) { writer.Write((byte)3); writer.Write(Convert.ToString(value, CultureInfo.InvariantCulture)); return; }
            var properties = Properties(value);
            if (properties != null) {
                writer.Write((byte)4);
                foreach (var item in properties) {
                    if (depth == 0 && settingsOnly && item.Key == "catalogue") continue;
                    if (catalogue && (item.Key == "status" || item.Key == "missing" || item.Key == "reason")) continue;
                    writer.Write(item.Key);
                    WriteValue(writer, item.Value, depth + 1, settingsOnly, depth == 0 && item.Key == "catalogue");
                }
                writer.Write(""); return;
            }
            IList list = value as IList;
            if (list != null) {
                writer.Write((byte)5); writer.Write(list.Count);
                foreach (object item in list) WriteValue(writer, item, depth + 1, settingsOnly, false);
                return;
            }
            throw new InvalidDataException("Only JSON-shaped metadata can be fingerprinted.");
        }
    }
}

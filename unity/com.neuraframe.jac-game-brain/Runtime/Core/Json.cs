// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// A small JSON reader and writer. Objects keep their key order (JsonObject), whole-number literals read as long,
// other numbers as double. Doubles are parsed with correct rounding and written so they read back to the same double.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Numerics;
using System.Text;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>A JSON object that keeps insertion order. Values are null, bool, long, double, string,
    /// List&lt;object&gt; or JsonObject.</summary>
    public class JsonObject : IEnumerable<KeyValuePair<string, object>>
    {
        readonly List<string> keys = new List<string>();
        readonly Dictionary<string, object> map = new Dictionary<string, object>(StringComparer.Ordinal);

        public JsonObject() { }

        public JsonObject(JsonObject other)
        {
            if (other == null) return;
            foreach (var kv in other) this[kv.Key] = kv.Value;
        }

        public int Count { get { return keys.Count; } }
        public IList<string> Keys { get { return keys.AsReadOnly(); } }

        public object this[string key]
        {
            get { object v; return map.TryGetValue(key, out v) ? v : null; }
            set
            {
                if (!map.ContainsKey(key)) keys.Add(key);
                map[key] = value;
            }
        }

        public bool ContainsKey(string key) { return map.ContainsKey(key); }
        public bool TryGetValue(string key, out object value) { return map.TryGetValue(key, out value); }

        public object Get(string key, object fallback)
        {
            object v;
            return map.TryGetValue(key, out v) ? v : fallback;
        }

        public bool Remove(string key)
        {
            if (!map.Remove(key)) return false;
            keys.Remove(key);
            return true;
        }

        public string GetString(string key, string fallback = null)
        {
            object v;
            return map.TryGetValue(key, out v) && v is string ? (string)v : fallback;
        }

        public double GetDouble(string key, double fallback)
        {
            object v;
            return map.TryGetValue(key, out v) && Json.IsNumber(v) ? Json.ToDouble(v) : fallback;
        }

        public JsonObject GetObject(string key)
        {
            object v;
            return map.TryGetValue(key, out v) ? v as JsonObject : null;
        }

        public List<object> GetList(string key)
        {
            object v;
            return map.TryGetValue(key, out v) ? v as List<object> : null;
        }

        public IEnumerator<KeyValuePair<string, object>> GetEnumerator()
        {
            for (int i = 0; i < keys.Count; i++) yield return new KeyValuePair<string, object>(keys[i], map[keys[i]]);
        }

        IEnumerator IEnumerable.GetEnumerator() { return GetEnumerator(); }

        public override string ToString() { return Json.Write(this); }
    }

    /// <summary>Thrown for text that is not valid JSON; the message says where.</summary>
    public sealed class JsonException : Exception
    {
        public JsonException(string message) : base(message) { }
    }

    public static class Json
    {
        // -- helpers ------------------------------------------------------------------------------------------

        public static bool IsNumber(object v)
        {
            return v is double || v is long || v is int || v is float;
        }

        /// <summary>A whole-number literal (Python int).</summary>
        public static bool IsInteger(object v) { return v is long || v is int; }

        public static double ToDouble(object v)
        {
            if (v is double) return (double)v;
            if (v is long) return (long)v;
            if (v is int) return (int)v;
            if (v is float) return (float)v;
            throw new InvalidCastException("not a number: " + Describe(v));
        }

        public static bool IsFinite(object v)
        {
            if (!IsNumber(v)) return false;
            double d = ToDouble(v);
            return !double.IsNaN(d) && !double.IsInfinity(d);
        }

        /// <summary>Python truthiness: null, false, 0, "", empty list and empty object are false.</summary>
        public static bool Truthy(object v)
        {
            if (v == null) return false;
            if (v is bool) return (bool)v;
            if (IsNumber(v)) return ToDouble(v) != 0.0;
            var s = v as string;
            if (s != null) return s.Length > 0;
            var l = v as List<object>;
            if (l != null) return l.Count > 0;
            var o = v as JsonObject;
            if (o != null) return o.Count > 0;
            return true;
        }

        /// <summary>A value as Python's %s would print it (None, True, False, numbers, text).</summary>
        public static string Describe(object v)
        {
            if (v == null) return "None";
            if (v is bool) return (bool)v ? "True" : "False";
            if (v is string) return (string)v;
            if (IsNumber(v)) return FormatNumber(v);
            return Write(v);
        }

        /// <summary>Python repr of a string ('x').</summary>
        public static string Repr(object v)
        {
            var s = v as string;
            if (s == null) return Describe(v);
            if (s.Contains("'") && !s.Contains("\"")) return "\"" + s + "\"";
            return "'" + s.Replace("\\", "\\\\").Replace("'", "\\'") + "'";
        }

        /// <summary>A deep copy of a JSON value.</summary>
        public static object Clone(object v)
        {
            var o = v as JsonObject;
            if (o != null)
            {
                var c = new JsonObject();
                foreach (var kv in o) c[kv.Key] = Clone(kv.Value);
                return c;
            }
            var l = v as List<object>;
            if (l != null)
            {
                var c = new List<object>(l.Count);
                foreach (var x in l) c.Add(Clone(x));
                return c;
            }
            return v;
        }

        public static List<object> List(params object[] items) { return new List<object>(items); }

        // -- reading ------------------------------------------------------------------------------------------

        public static object Parse(string text)
        {
            if (text == null) throw new JsonException("no text to read");
            var p = new Parser(text);
            p.SkipWs();
            var v = p.Value();
            p.SkipWs();
            if (p.Pos < text.Length) throw p.Error("extra text after the JSON value");
            return v;
        }

        public static JsonObject ParseObject(string text)
        {
            var o = Parse(text) as JsonObject;
            if (o == null) throw new JsonException("the JSON is not an object");
            return o;
        }

        sealed class Parser
        {
            readonly string s;
            public int Pos;

            public Parser(string text)
            {
                s = text;
                Pos = text.Length > 0 && text[0] == '\uFEFF' ? 1 : 0;
            }

            public JsonException Error(string what)
            {
                int line = 1, col = 1;
                for (int i = 0; i < Pos && i < s.Length; i++)
                {
                    if (s[i] == '\n') { line++; col = 1; }
                    else col++;
                }
                return new JsonException("JSON: " + what + " at line " + line + ", column " + col);
            }

            public void SkipWs()
            {
                while (Pos < s.Length)
                {
                    char c = s[Pos];
                    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') Pos++;
                    else break;
                }
            }

            public object Value()
            {
                if (Pos >= s.Length) throw Error("unexpected end of text");
                char c = s[Pos];
                switch (c)
                {
                    case '{': return Obj();
                    case '[': return Arr();
                    case '"': return Str();
                    case 't': Word("true"); return true;
                    case 'f': Word("false"); return false;
                    case 'n': Word("null"); return null;
                    case 'N': Word("NaN"); return double.NaN;
                    case 'I': Word("Infinity"); return double.PositiveInfinity;
                    default:
                        if (c == '-' || (c >= '0' && c <= '9')) return Num();
                        throw Error("unexpected character '" + c + "'");
                }
            }

            void Word(string w)
            {
                if (string.CompareOrdinal(s, Pos, w, 0, w.Length) != 0) throw Error("expected " + w);
                Pos += w.Length;
            }

            JsonObject Obj()
            {
                var o = new JsonObject();
                Pos++;
                SkipWs();
                if (Pos < s.Length && s[Pos] == '}') { Pos++; return o; }
                while (true)
                {
                    SkipWs();
                    if (Pos >= s.Length || s[Pos] != '"') throw Error("expected a key in quotes");
                    string k = Str();
                    SkipWs();
                    if (Pos >= s.Length || s[Pos] != ':') throw Error("expected ':'");
                    Pos++;
                    SkipWs();
                    o[k] = Value();
                    SkipWs();
                    if (Pos >= s.Length) throw Error("unexpected end of text in an object");
                    if (s[Pos] == ',') { Pos++; continue; }
                    if (s[Pos] == '}') { Pos++; return o; }
                    throw Error("expected ',' or '}'");
                }
            }

            List<object> Arr()
            {
                var l = new List<object>();
                Pos++;
                SkipWs();
                if (Pos < s.Length && s[Pos] == ']') { Pos++; return l; }
                while (true)
                {
                    SkipWs();
                    l.Add(Value());
                    SkipWs();
                    if (Pos >= s.Length) throw Error("unexpected end of text in a list");
                    if (s[Pos] == ',') { Pos++; continue; }
                    if (s[Pos] == ']') { Pos++; return l; }
                    throw Error("expected ',' or ']'");
                }
            }

            string Str()
            {
                Pos++;
                StringBuilder sb = null;
                int start = Pos;
                while (true)
                {
                    if (Pos >= s.Length) throw Error("unterminated text");
                    char c = s[Pos];
                    if (c == '"')
                    {
                        string r = sb == null ? s.Substring(start, Pos - start) : sb.Append(s, start, Pos - start).ToString();
                        Pos++;
                        return r;
                    }
                    if (c == '\\')
                    {
                        if (sb == null) sb = new StringBuilder();
                        sb.Append(s, start, Pos - start);
                        Pos++;
                        if (Pos >= s.Length) throw Error("unterminated escape");
                        char e = s[Pos];
                        switch (e)
                        {
                            case '"': sb.Append('"'); break;
                            case '\\': sb.Append('\\'); break;
                            case '/': sb.Append('/'); break;
                            case 'b': sb.Append('\b'); break;
                            case 'f': sb.Append('\f'); break;
                            case 'n': sb.Append('\n'); break;
                            case 'r': sb.Append('\r'); break;
                            case 't': sb.Append('\t'); break;
                            case 'u':
                                if (Pos + 4 >= s.Length) throw Error("short \\u escape");
                                int code;
                                if (!int.TryParse(s.Substring(Pos + 1, 4), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out code))
                                    throw Error("bad \\u escape");
                                sb.Append((char)code);
                                Pos += 4;
                                break;
                            default: throw Error("unknown escape \\" + e);
                        }
                        Pos++;
                        start = Pos;
                        continue;
                    }
                    if (c < 0x20) throw Error("control character in text");
                    Pos++;
                }
            }

            object Num()
            {
                int start = Pos;
                bool neg = false;
                if (s[Pos] == '-')
                {
                    neg = true;
                    Pos++;
                    if (Pos < s.Length && s[Pos] == 'I') { Word("Infinity"); return double.NegativeInfinity; }
                }
                int intStart = Pos;
                while (Pos < s.Length && s[Pos] >= '0' && s[Pos] <= '9') Pos++;
                int intEnd = Pos;
                if (intEnd == intStart) throw Error("expected digits");
                int fracStart = -1, fracEnd = -1;
                bool isInt = true;
                if (Pos < s.Length && s[Pos] == '.')
                {
                    isInt = false;
                    Pos++;
                    fracStart = Pos;
                    while (Pos < s.Length && s[Pos] >= '0' && s[Pos] <= '9') Pos++;
                    fracEnd = Pos;
                    if (fracEnd == fracStart) throw Error("expected digits after '.'");
                }
                long exp = 0;
                if (Pos < s.Length && (s[Pos] == 'e' || s[Pos] == 'E'))
                {
                    isInt = false;
                    Pos++;
                    bool eneg = false;
                    if (Pos < s.Length && (s[Pos] == '+' || s[Pos] == '-')) { eneg = s[Pos] == '-'; Pos++; }
                    int es = Pos;
                    while (Pos < s.Length && s[Pos] >= '0' && s[Pos] <= '9')
                    {
                        if (exp < 100000) exp = exp * 10 + (s[Pos] - '0');
                        Pos++;
                    }
                    if (Pos == es) throw Error("expected exponent digits");
                    if (eneg) exp = -exp;
                }
                if (isInt)
                {
                    long whole;
                    if (long.TryParse(s.Substring(start, Pos - start), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out whole))
                        return whole;
                }
                var digits = new StringBuilder();
                digits.Append(s, intStart, intEnd - intStart);
                if (fracStart >= 0)
                {
                    digits.Append(s, fracStart, fracEnd - fracStart);
                    exp -= fracEnd - fracStart;
                }
                double d = DecimalToDouble(digits.ToString(), exp);
                return neg ? -d : d; // a whole number beyond the long range reads as the nearest double
            }
        }

        static readonly double[] Pow10 =
        {
            1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18,
            1e19, 1e20, 1e21, 1e22
        };

        /// <summary>digits * 10^exp10 as the nearest double (ties to even).</summary>
        public static double DecimalToDouble(string digits, long exp10)
        {
            int i = 0;
            while (i < digits.Length - 1 && digits[i] == '0') i++;
            digits = digits.Substring(i);
            // drop trailing zeros into the exponent
            int end = digits.Length;
            while (end > 1 && digits[end - 1] == '0') { end--; exp10++; }
            digits = digits.Substring(0, end);
            if (digits == "0") return 0.0;
            int n = digits.Length;
            if (n <= 15 && exp10 >= -22 && exp10 <= 22)
            {
                double m = long.Parse(digits, CultureInfo.InvariantCulture);
                return exp10 >= 0 ? m * Pow10[exp10] : m / Pow10[-exp10];
            }
            if (exp10 + n > 310) return double.PositiveInfinity;
            if (exp10 + n < -326) return 0.0;
            BigInteger num = BigInteger.Parse(digits, CultureInfo.InvariantCulture);
            BigInteger den = BigInteger.One;
            if (exp10 >= 0) num *= BigInteger.Pow(10, (int)exp10);
            else den = BigInteger.Pow(10, (int)(-exp10));
            return RatioToDouble(num, den);
        }

        static long BitLength(BigInteger v)
        {
            byte[] b = v.ToByteArray();
            int top = b.Length - 1;
            while (top > 0 && b[top] == 0) top--;
            int bits = 0;
            int x = b[top];
            while (x > 0) { bits++; x >>= 1; }
            return top * 8L + bits;
        }

        static double RatioToDouble(BigInteger num, BigInteger den)
        {
            long e2 = BitLength(num) - BitLength(den);
            long shift = 53 - e2; // value * 2^shift has about 53 bits
            BigInteger q, r, d2;
            for (int guard = 0; ; guard++)
            {
                BigInteger n2 = shift >= 0 ? num << (int)shift : num;
                d2 = shift >= 0 ? den : den << (int)(-shift);
                q = BigInteger.DivRem(n2, d2, out r);
                if (guard > 4) break;
                if (q >= (BigInteger.One << 53)) { shift--; continue; }
                if (q < (BigInteger.One << 52)) { shift++; continue; }
                break;
            }
            long exponent = 52 - shift; // unbiased exponent of the result
            if (exponent < -1022)
            {
                // subnormal: quotient in units of 2^-1074
                shift = 1074;
                BigInteger n2 = num << 1074;
                d2 = den;
                q = BigInteger.DivRem(n2, d2, out r);
                q = RoundHalfEven(q, r, d2);
                return BitConverter.Int64BitsToDouble((long)q);
            }
            q = RoundHalfEven(q, r, d2);
            if (q == (BigInteger.One << 53)) { q >>= 1; exponent++; }
            if (exponent > 1023) return double.PositiveInfinity;
            long bits = ((exponent + 1023) << 52) | ((long)q - (1L << 52));
            return BitConverter.Int64BitsToDouble(bits);
        }

        static BigInteger RoundHalfEven(BigInteger q, BigInteger r, BigInteger d)
        {
            int c = (r * 2).CompareTo(d);
            if (c > 0 || (c == 0 && !q.IsEven)) return q + 1;
            return q;
        }

        // -- writing ------------------------------------------------------------------------------------------

        /// <summary>Writes compact JSON (", " and ": " separators like Python's json.dumps). Non-ASCII text is
        /// escaped as \uXXXX, so the output is plain ASCII.</summary>
        public static string Write(object v)
        {
            var sb = new StringBuilder();
            WriteTo(sb, v);
            return sb.ToString();
        }

        public static void WriteTo(StringBuilder sb, object v)
        {
            if (v == null) { sb.Append("null"); return; }
            if (v is bool) { sb.Append((bool)v ? "true" : "false"); return; }
            var s = v as string;
            if (s != null) { WriteString(sb, s); return; }
            if (IsNumber(v)) { sb.Append(FormatNumber(v)); return; }
            var o = v as JsonObject;
            if (o != null)
            {
                sb.Append('{');
                bool first = true;
                foreach (var kv in o)
                {
                    if (!first) sb.Append(", ");
                    first = false;
                    WriteString(sb, kv.Key);
                    sb.Append(": ");
                    WriteTo(sb, kv.Value);
                }
                sb.Append('}');
                return;
            }
            var dict = v as IDictionary;
            if (dict != null)
            {
                var keys = new List<string>();
                foreach (var k in dict.Keys) keys.Add(Convert.ToString(k, CultureInfo.InvariantCulture));
                sb.Append('{');
                bool first = true;
                foreach (DictionaryEntry kv in dict)
                {
                    if (!first) sb.Append(", ");
                    first = false;
                    WriteString(sb, Convert.ToString(kv.Key, CultureInfo.InvariantCulture));
                    sb.Append(": ");
                    WriteTo(sb, kv.Value);
                }
                sb.Append('}');
                return;
            }
            var list = v as IEnumerable;
            if (list != null)
            {
                sb.Append('[');
                bool first = true;
                foreach (var x in list)
                {
                    if (!first) sb.Append(", ");
                    first = false;
                    WriteTo(sb, x);
                }
                sb.Append(']');
                return;
            }
            throw new ArgumentException("cannot write a " + v.GetType().Name + " as JSON");
        }

        static void WriteString(StringBuilder sb, string s)
        {
            sb.Append('"');
            foreach (char c in s)
            {
                switch (c)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    case '\b': sb.Append("\\b"); break;
                    case '\f': sb.Append("\\f"); break;
                    default:
                        if (c < 0x20 || c > 0x7E) sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                        else sb.Append(c);
                        break;
                }
            }
            sb.Append('"');
        }

        public static string FormatNumber(object v)
        {
            if (v is long) return ((long)v).ToString(CultureInfo.InvariantCulture);
            if (v is int) return ((int)v).ToString(CultureInfo.InvariantCulture);
            return FormatDouble(ToDouble(v));
        }

        /// <summary>A double as text that reads back to the same double (shortest form where the runtime gives it,
        /// else 17 significant digits, else the exact decimal value). Whole numbers keep a ".0" like Python.</summary>
        public static string FormatDouble(double d)
        {
            if (double.IsNaN(d)) return "NaN";
            if (double.IsPositiveInfinity(d)) return "Infinity";
            if (double.IsNegativeInfinity(d)) return "-Infinity";
            if (d == 0.0) return (1.0 / d) < 0 ? "-0.0" : "0.0";
            string t = d.ToString("R", CultureInfo.InvariantCulture);
            if (!RoundTrips(t, d))
            {
                t = d.ToString("G17", CultureInfo.InvariantCulture);
                if (!RoundTrips(t, d)) t = ExactDecimal(d);
            }
            t = t.Replace("E", "e");
            if (t.IndexOf('.') < 0 && t.IndexOf('e') < 0) t += ".0";
            return t;
        }

        static bool RoundTrips(string t, double d)
        {
            try
            {
                object back = Parse(t);
                return IsNumber(back) && BitConverter.DoubleToInt64Bits(ToDouble(back)) == BitConverter.DoubleToInt64Bits(d);
            }
            catch (JsonException) { return false; }
        }

        /// <summary>Python's "%.6f": the exact binary value rounded half to even at six decimals (a negative value
        /// keeps its sign even when it rounds to zero, like Python).</summary>
        public static string FormatFixed6(double d)
        {
            if (double.IsNaN(d)) return "nan";
            if (double.IsInfinity(d)) return d > 0 ? "inf" : "-inf";
            long bits = BitConverter.DoubleToInt64Bits(d);
            bool neg = bits < 0;
            int exp = (int)((bits >> 52) & 0x7FF);
            long man = bits & 0xFFFFFFFFFFFFFL;
            if (exp == 0) exp = 1; else man |= 1L << 52;
            exp -= 1075;
            // value * 10^6 = man * 2^exp * 10^6 = num / den
            BigInteger num = new BigInteger(man) * BigInteger.Pow(10, 6);
            BigInteger den = BigInteger.One;
            if (exp >= 0) num <<= exp; else den <<= -exp;
            BigInteger r;
            BigInteger q = BigInteger.DivRem(num, den, out r);
            q = RoundHalfEven(q, r, den);
            string digits = q.ToString(CultureInfo.InvariantCulture).PadLeft(7, '0');
            string body = digits.Substring(0, digits.Length - 6) + "." + digits.Substring(digits.Length - 6);
            return neg ? "-" + body : body;
        }

        static string ExactDecimal(double d)
        {
            long bits = BitConverter.DoubleToInt64Bits(d);
            bool neg = bits < 0;
            int exp = (int)((bits >> 52) & 0x7FF);
            long man = bits & 0xFFFFFFFFFFFFFL;
            if (exp == 0) exp = 1; else man |= 1L << 52;
            exp -= 1075;
            string body;
            if (exp >= 0) body = (new BigInteger(man) << exp).ToString(CultureInfo.InvariantCulture);
            else
            {
                string digs = (new BigInteger(man) * BigInteger.Pow(5, -exp)).ToString(CultureInfo.InvariantCulture);
                int point = -exp;
                if (digs.Length <= point) digs = new string('0', point - digs.Length + 1) + digs;
                body = digs.Substring(0, digs.Length - point) + "." + digs.Substring(digs.Length - point).TrimEnd('0');
                if (body.EndsWith(".")) body += "0";
            }
            return neg ? "-" + body : body;
        }
    }
}

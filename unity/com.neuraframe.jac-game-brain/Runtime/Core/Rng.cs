// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
using System;
using System.Text;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>Park-Miller "minimal standard" generator (48271, mod 2^31 - 1). Every product fits a double and a
    /// long exactly, so every runtime (Python, GDScript, Luau, Rust, C#) draws the same sequence from the same seed.</summary>
    public sealed class Rng
    {
        public const long M = 2147483647;

        /// <summary>The generator state (saved and restored with a brain).</summary>
        public long S;

        public Rng(long seed) { S = SeedState(seed); }

        /// <summary>Spreads a seed before the generator starts: four xorshift32 rounds, then into 1..M-1.</summary>
        public static long SeedState(long seed)
        {
            ulong a = seed < 0 ? (ulong)(-(seed + 1)) + 1UL : (ulong)seed;
            ulong x = a & 0xFFFFFFFFUL;
            if (x == 0) x = 0x9E3779B9UL;
            for (int i = 0; i < 4; i++)
            {
                x ^= (x << 13) & 0xFFFFFFFFUL;
                x ^= x >> 17;
                x ^= (x << 5) & 0xFFFFFFFFUL;
            }
            return (long)(x % (ulong)(M - 1)) + 1;
        }

        public long Next()
        {
            S = (S * 48271) % M;
            return S;
        }

        /// <summary>A draw in (0, 1).</summary>
        public double Randf() { return Next() / (double)M; }

        /// <summary>A draw in 0..n-1.</summary>
        public int Randi(int n) { return (int)(Next() % n); }

        /// <summary>A slot's own seed from a roster (or match) seed and a text id: a polynomial hash over the UTF-8
        /// bytes of "&lt;seed&gt;:&lt;slot&gt;" modulo 2^31 - 1, then into 1..2000000000.</summary>
        public static long SlotSeed(long rosterSeed, string slot)
        {
            long h = 7;
            byte[] bytes = Encoding.UTF8.GetBytes(rosterSeed.ToString(System.Globalization.CultureInfo.InvariantCulture) + ":" + slot);
            foreach (byte b in bytes) h = (h * 131 + b) % 2147483647;
            return h % 2000000000 + 1;
        }
    }
}

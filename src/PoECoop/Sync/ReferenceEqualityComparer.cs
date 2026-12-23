using System.Collections.Generic;
using System.Runtime.CompilerServices;

namespace PoECoop.Sync
{
    /// <summary>
    /// Identity-only comparer for UnityEngine.Object keys so destroyed objects
    /// remain findable and removable instead of collapsing under Unity's == operator.
    /// </summary>
    internal sealed class ReferenceEqualityComparer<T> : IEqualityComparer<T> where T : class
    {
        public static readonly ReferenceEqualityComparer<T> Instance = new ReferenceEqualityComparer<T>();

        public bool Equals(T x, T y) => ReferenceEquals(x, y);

        public int GetHashCode(T obj) => RuntimeHelpers.GetHashCode(obj);
    }
}

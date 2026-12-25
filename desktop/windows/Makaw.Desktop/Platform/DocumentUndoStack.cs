namespace Makaw.Desktop.Platform;

/// <summary>
/// Bounded undo/redo history stack used across all Makaw authoring studios.
/// </summary>
internal sealed class DocumentUndoStack<T>
{
    private readonly int _maxEntries;
    private readonly IEqualityComparer<T> _comparer;
    private readonly Stack<T> _undo = new();
    private readonly Stack<T> _redo = new();

    internal DocumentUndoStack(int maxEntries = 100, IEqualityComparer<T>? comparer = null)
    {
        _maxEntries = Math.Max(8, maxEntries);
        _comparer = comparer ?? EqualityComparer<T>.Default;
    }

    internal bool CanUndo => _undo.Count > 0;
    internal bool CanRedo => _redo.Count > 0;
    internal int Count => _undo.Count;

    internal void Clear()
    {
        _undo.Clear();
        _redo.Clear();
    }

    internal void Push(T state)
    {
        if (_undo.Count > 0 && _comparer.Equals(_undo.Peek(), state))
        {
            return;
        }

        if (_undo.Count >= _maxEntries)
        {
            var trimmed = _undo.ToArray();
            _undo.Clear();
            // trimmed[0] is top of stack, trimmed[^1] is oldest
            for (var i = _maxEntries - 2; i >= 0; i--)
            {
                _undo.Push(trimmed[i]);
            }
        }

        _undo.Push(state);
        _redo.Clear();
    }

    internal bool Undo(T current, out T previous)
    {
        if (_undo.Count == 0)
        {
            previous = current;
            return false;
        }

        previous = _undo.Pop();
        _redo.Push(current);
        return true;
    }

    internal bool Redo(T current, out T next)
    {
        if (_redo.Count == 0)
        {
            next = current;
            return false;
        }

        next = _redo.Pop();
        _undo.Push(current);
        return true;
    }
}

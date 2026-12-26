using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Tide;

// Two samples per second, including both ends of a 60-second chart.
public sealed class History : Control
{
    readonly Queue<ulong> samples = new();
    const int Count = 121;

    internal void Sample(ulong? rate)
    {
        if (rate == null) samples.Clear();
        else
        {
            if (samples.Count == Count) samples.Dequeue();
            samples.Enqueue(rate.Value);
        }
        ToolTip = "Peak over the last minute: " + Transfer.Rate(samples.DefaultIfEmpty().Max());
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext dc)
    {
        if (Foreground is not SolidColorBrush brush || ActualHeight < 4) return;
        var y = ActualHeight - 1;
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));
        dc.PushOpacity(.22);
        dc.DrawLine(new Pen(brush, 1), new Point(0, y), new Point(ActualWidth, y));
        dc.Pop();
        if (samples.Count < 2) return;
        var peak = Math.Max(1UL, samples.Max());
        var step = ActualWidth / (Count - 1);
        var start = (Count - samples.Count) * step;
        var points = samples.Select((n, i) => new Point(start + i * step, y - (y - 2) * n / peak)).ToArray();
        var path = new StreamGeometry();
        using (var ctx = path.Open())
        {
            ctx.BeginFigure(points[0], true, false);
            ctx.PolyLineTo(points[1..], true, true);
            ctx.LineTo(new Point(ActualWidth, y), false, false);
            ctx.LineTo(new Point(start, y), false, false);
        }
        Color Faded(byte alpha) => Color.FromArgb(alpha, brush.Color.R, brush.Color.G, brush.Color.B);
        dc.DrawGeometry(new LinearGradientBrush(Faded(87), Faded(6), 90), new Pen(brush, 1.8), path);
    }
}

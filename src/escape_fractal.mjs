// Sample the complex plane outside the interpreter, then emit ordinary
// Animator paths so the saved drawing doesn't depend on the generator.
const juliaConstants = {
  spiral: [-0.8, 0.156],
  basilica: [-1, 0],
  rabbit: [-0.123, 0.745],
};

function staysBounded(x, y, cx, cy, iterations) {
  for (let i = 0; i < iterations; i++) {
    const xx = x * x;
    const yy = y * y;
    if (xx + yy > 4) return false;
    y = 2 * x * y + cy;
    x = xx - yy + cx;
  }
  return x * x + y * y <= 4;
}

export function source(kind, detail, zoom, preset) {
  const mandelbrot = kind === "mandelbrot";
  const [cx, cy] = juliaConstants[preset] ?? juliaConstants.spiral;
  const resolution = 48 + 24 * detail;
  const iterations = 24 + 20 * detail;
  const width = (mandelbrot ? 3.1 : 3.6) / zoom;
  // As magnification increases, move toward the valley between the main
  // cardioid and the period-two bulb instead of magnifying the solid core.
  const focus = (zoom - 1) / 5;
  const centerX = mandelbrot ? -0.65 - 0.10 * focus : 0;
  const centerY = mandelbrot ? 0.10 * focus : 0;
  const step = 800 / resolution;
  const coordinate = index => Math.round(-400 + index * step);
  const lines = [
    mandelbrot
      ? "// Mandelbrot: z starts at zero; c varies across the plane."
      : `// Julia: c = (${cx}, ${cy}); z varies across the plane.`,
    `// ${resolution} samples per side, ${iterations} iterations, ${zoom}x zoom.`,
    "// Each stroke covers a run of neighboring samples that did not escape.",
    "fn draw(shape_slider: Int) -> List(Path) {",
    "  let scale = 100 + shape_slider / 4",
    "  [",
  ];

  for (let row = 0; row < resolution; row++) {
    const py = centerY - ((row + 0.5) / resolution - 0.5) * width;
    const y = coordinate(row + 0.5);
    const time = Math.floor(row * 40 / resolution);
    let start = -1;
    for (let col = 0; col <= resolution; col++) {
      const px = centerX + ((col + 0.5) / resolution - 0.5) * width;
      const inside = col < resolution && (mandelbrot
        ? staysBounded(0, 0, px, py, iterations)
        : staysBounded(px, py, cx, cy, iterations));
      if (inside && start === -1) start = col;
      if (!inside && start !== -1) {
        const a = coordinate(start);
        const b = coordinate(col);
        const thickness = Math.ceil(step);
        lines.push(`    Path(Line(Point(${a} * scale / 100, ${y} * scale / 100), Point(${b} * scale / 100, ${y} * scale / 100)), ${time}, ${time + 4}, ${thickness} * scale / 100),`);
        start = -1;
      }
    }
  }
  return [...lines, "  ]", "}", ""].join("\n");
}

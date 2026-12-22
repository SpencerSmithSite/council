// The plans, the daily lists and the widgets' shared data live in
// CouncilShared, a module with no dependencies so the widget extension can
// link it without GRDB, ONNX Runtime or MLX. Everything that imports
// CouncilCore sees them as before.
@_exported import CouncilShared

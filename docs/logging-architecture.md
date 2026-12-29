# Logging and cross-cutting concerns in Docky

Docky uses explicit seams for cross-cutting concerns instead of runtime AOP or a general
aspect framework. This page records the decision and the constraints for any future
logging macro.

## Current seam: path-scoped `DockyLog`

`DockyLog` is the logging aspect. Every log or measurement carries a category path such as
`workspace`, `windowserver` or `compositor.gpu`:

- `docky.logLevel` sets the global level (`off < error < info < debug < trace`).
- `docky.logPathLevels` adds per-path overrides in `path=level` form; the most specific
  path wins and matches its descendants. See [settings-performance.md](settings-performance.md).
- `DockyLog.time` and `DockyLog.timing` are reusable around advice. Durations at or above
  the 50 ms threshold surface as `SLOW` even when logging is off, unless the path is
  explicitly disabled.
- The path is also the OSLog category, so Console filtering matches the in-app overrides.
- The measurement sink feeding the Performance Inspector and HUD is independent of whether
  a log line is written.

| AOP concept | Docky mechanism |
| --- | --- |
| Aspect | `DockyLog`, measurement stores, `CompositorDiagnostics` |
| Join point | Explicit `DockyLog.time`/`timing`/`write` calls and compositor probes |
| Advice | Timing/measurement wrappers and path-scoped log output |
| Pointcut | `docky.logPathLevels` path filters, recording flags, environment switches |
| Weaving | Explicit calls in services, decorator wrappers at protocol seams, SwiftUI observation and modifiers |

## Decision

- **No runtime AOP or swizzling.** The Objective-C runtime libraries require `@objc dynamic`
  methods, cannot intercept Swift structs, protocol extensions, closures or SwiftUI view
  bodies, and add hidden control flow and distribution risk. They are rejected for both the
  Developer ID and App Store targets.
- **No general AOP framework.** The closest compile-time mechanism is a Swift function
  body macro (SE-0415), but it is attached per function, allows one body macro per
  declaration, has no pointcut language and adds a compiler-plugin dependency. General
  closure-based advice APIs also erase return values and repeat typed closures at every
  call site, which is heavier than an explicit `DockyLog.time` call.
- **Keep service policies behind the right seam.** Retry, cache, authorization and similar
  policies belong in decorators around an existing protocol boundary, not in logging hooks.
- **SwiftUI uses observation and modifiers.** Use `@Observable`, view modifiers, `.task`,
  `.onChange` and environment values; never log or measure from a SwiftUI view body.
- **Compositor and AppKit work stays in the owning service.** `CompositorDiagnostics`,
  `MainWindow` and similar services own permanent measurements because they own the layer
  and window work.

## Future focused logging macro

If repeated `DockyLog.time` wrappers become burdensome, the only acceptable macro is a
small Docky-specific package whose named macros expand directly to `DockyLog`:

```swift
@DockyTimed(path: "workspace", name: "refresh")
func refresh() { ... }
```

Constraints for any such macro:

- No advice closures at the call site and no type-erased `Any` results; the macro takes
  only path and name metadata and expands to existing `DockyLog` calls.
- Preserve path matching, OSLog category, measurement sink and `off`-level behavior.
- Preserve `@MainActor` isolation, `async`/`throws` semantics and value-type behavior under
  `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`.
- Justify its compiler-plugin and build-time cost with a worktree spike and a Release build
  measurement before adoption.

The broader Swift language and library evaluation is in the docs repository
`swift-aspect-oriented-programming` under `~/work/docs/`.

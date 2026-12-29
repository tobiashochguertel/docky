# Logging and cross-cutting concerns in Docky

Docky uses explicit seams for cross-cutting concerns instead of runtime AOP or a general
aspect framework. This page records the decision and the constraints for any future
logging macro.

## Current seam: path-scoped `DockyLog`

`DockyLog` is the logging aspect. Every log or measurement carries a category path such as
`workspace`, `windowserver` or `compositor.gpu`:

- `DockyLogPath` defines the typed constants for the permanent paths (`DockyLogPath.workspace`,
  `DockyLogPath.compositorGPU`). Their raw values are the category strings, so they stay
  compatible with `docky.logPathLevels`, path matching and OSLog categories. Call sites pass
  the typed path to `DockyLog`; the `String` overloads remain for tests and dynamic paths.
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

## Focused logging macro evaluation

A throwaway worktree spike tested a small local `DockyLogMacros` package on 2026-12-29.
The package declared two function body macros (SE-0415, using `swift-syntax` 603.0.2)
that expanded directly to existing `DockyLog` calls without call-site closures or
type-erased results:

```swift
@DockyTimed(DockyLogPath.workspace, "refresh")
func refresh() { ... }
```

`WorkspaceService.refresh()` was converted to `@DockyTimed`, and five tests passed for
`@DockyTimed` and `@DockyLogged` covering sync, `async`/`throws`, thrown errors, a
mutating struct method, `@MainActor` default isolation, typed path metadata and logging
at `off` while still delivering the measurement. The spike showed that preserving an
implicit return required explicit handling, two body macros could not be stacked on one
declaration, and the package added a `swift-syntax` dependency and `Package.resolved` pin
to both app targets.

Build cost on the same machine (clean derived data, `CODE_SIGNING_ALLOWED=NO`):

| Scenario | Without macro | With macro | Delta |
| --- | --- | --- | --- |
| Clean Debug `build-for-testing` | 78.45 s | 111.06 s | +32.61 s (+42%) |
| Incremental Debug (touch one source file) | 21.37 s | 26.70 s | +5.33 s (+25%) |
| Clean Release build | 442.67 s | 669.82 s | +227.15 s (+51%) |

The coverage did not justify that cost. A body macro applies only to whole function
declarations, whereas Docky has 32 `DockyLog.time` calls, 33 `DockyLog.timing` calls and 84
`DockyLog.write` calls. Most timing calls wrap inline blocks or expressions with dynamic
names, many timings are measured after the operation with an existing start instant, and
logging calls sit in branches and callbacks. Only a few timing calls cover an entire
function body (for example `WorkspaceService.refresh()` and
`AppleScriptService.executeDescriptorOnScriptQueue`).

**Decision: reject a focused logging macro package for now.** Keep the explicit
`DockyLog.time`/`timing`/`write` calls with typed `DockyLogPath` constants; revisit macros
only if a broader need or reduced compiler-plugin cost changes the trade-off.

The broader Swift language and library evaluation is in the docs repository
`swift-aspect-oriented-programming` under `~/work/docs/`.

# Architecture Decision Records

Architecture decisions for Docky. Each ADR lives in its own directory:

```text
docs/adrs/<index>-<title>/
├── README.md          # the ADR and specification
└── assets/            # PlantUML/C4 sources and rendered SVGs
```

| ADR | Title | Status | Date |
| --- | --- | --- | --- |
| [0001](0001-unified-app-discovery-service/README.md) | Unified App Discovery Service | Accepted | 2026-12-06 |
| [0002](0002-all-displays-dock/README.md) | All-Displays Dock Mode | Proposed | 2026-12-13 |
| [0003](0003-performance-inspector-dock-and-folders/README.md) | Extend the Performance Inspector to the dock, tiles and folders | Proposed | 2026-12-14 |

## Adding an ADR

1. Create the next numbered directory: `docs/adrs/<index>-<speaking-title>/`.
2. Write the decision and specification in `README.md` with the metadata table at the top.
3. Put PlantUML/C4 sources and rendered diagrams in `assets/`.
4. Lint the C4 diagrams and render them before committing:

   ```bash
   plantuml-lint lint assets/L2-*.puml assets/L3-*.puml
   plantuml-render render assets/*.puml -t svg
   ```

5. Add the ADR to the table above.

# Architecture Decision Records

Architecture decisions for Docky. Each ADR lives in its own directory:

```text
docs/adrs/<index>-<title>/
├── README.md          # the ADR and specification
└── assets/            # PlantUML/C4 sources and rendered SVGs
```

| ADR | Title | Status | Date |
| --- | --- | --- | --- |
| [0001](0001-unified-app-discovery-service/README.md) | Unified App Discovery Service | Proposed | 2026-12-06 |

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

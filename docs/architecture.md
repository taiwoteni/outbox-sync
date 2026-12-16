# Architecture

## Context

Who and what the package talks to.

```mermaid
flowchart LR
    app([App using the package]) --> pkg[Package]
    pkg -->|HTTP| server[Reference server]
    example([example/ app]) --> pkg
```

## Main flow

The one path that matters most, step by step.

```mermaid
sequenceDiagram
    participant A as App
    participant P as Package
    participant S as Server
    A->>P: Call the public API
    P->>S: Request, if the package talks to a server
    S-->>P: Response
    P-->>A: Result
```

## Data model

The core types or tables and the one invariant each must keep.

## Where state lives

What is stored, where (device, server, memory), and what is safe to lose.

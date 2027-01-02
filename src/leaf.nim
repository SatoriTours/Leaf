## Leaf public entry selects the platform at compile time.
when defined(android):
  import leaf/mobile
  export mobile
  template run*(args:varargs[untyped]):untyped =
    {.error: "Android uses registerAndroidApplication(factory), not desktop run".}
else:
  ## Leaf's native Nim API. Headless mode links no desktop GUI backend.
  import leaf/[core, widgets, height_index, view, routing, native_theme]
  import leaf/components
  # Keep NodeKind symbols ahead of the identically named widget constructors.
  export core except keyStorageBytesInternal, itemIndexInternal, stageRowsInternal
  export widgets except canvasNodeInternal
  export height_index, view, routing, native_theme
  ## `leaf` is the small application-facing facade. Import `leaf/components`
  ## explicitly when code needs the lower-level component runtime constructor.
  export components except componentApplication
  when not defined(js):
    import leaf/runner
    export runner

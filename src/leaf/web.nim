## Browser project entry: the build supplies an empty mount and inert assets.
when not defined(js): {.error: "leaf/web requires nim js".}
import std/dom
import ./[app_resources, backend, core, web_assets, web_fetch]
import ./backends/browser_dom
export app_resources, web_fetch

type WebProjectHost* = ref object
  mount: DomMount
  resources: HostResources

proc textLength(el: Element): int {.importjs: "#.textContent.length".}

proc mountWebProject*(factory: proc(resources: HostResources): Application,
                      mode = compatible): WebProjectHost =
  let root = document.getElementById("leaf-root")
  let package = document.getElementById("leaf-assets")
  if root == nil or package == nil or factory == nil: fail("missing web project host, assets or factory")
  if package.textLength > MaxWebEncodedBytes: fail("web asset package is too large")
  let resources = preparedWebResources($package.textContent)
  try:
    result = WebProjectHost(resources: resources, mount: mountDom(root,factory(resources),mode))
  except:
    resources.close()
    raise

proc close*(host: WebProjectHost) =
  if host != nil:
    try: host.mount.close()
    finally: host.resources.close()

proc invalidateDomFonts*(host: WebProjectHost) =
  ## Notify this mount about CSSOM or already-loaded FontFace changes that
  ## do not produce a normal browser font-loading event.
  if host != nil: host.mount.invalidateDomFonts()

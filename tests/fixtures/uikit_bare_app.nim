## Valid project factory with no bundled assets.
import leaf
import leaf/app_resources

component BarePage:
  view:
    text "No assets"

proc projectDemoApp*(resources: HostResources): Application =
  app(BarePage, (), title = "Bare")

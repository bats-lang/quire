(* Every platform and every choice has a look: Firefox on a Mac is HIG,
   Chrome on a Mac and a WebView are Material, Chrome on an iPhone is
   Material though its engine is WebKit, and a look chosen in Settings is
   that look on any platform, and Windows is Fluent whatever the engine
   (keyword: platform look) *)
fn _static_matched (): @(look, look, look, look, look, look, look, look) =
  @(look_of(LookAsDevice(), LookEngineGecko(), LookBrandFirefox(), LookOsMacOs(), LookShellBrowser()),
    look_of(LookAsDevice(), LookEngineBlink(), LookBrandChrome(), LookOsMacOs(), LookShellBrowser()),
    look_of(LookAsDevice(), LookEngineBlink(), LookBrandUnexpected(), LookOsIos(), LookShellWebView()),
    look_of(LookAsDevice(), LookEngineWebKit(), LookBrandChrome(), LookOsIos(), LookShellBrowser()),
    look_of(LookAlwaysHig(), LookEngineBlink(), LookBrandChrome(), LookOsWindows(), LookShellBrowser()),
    look_of(LookAlwaysAdwaita(), LookEngineGecko(), LookBrandFirefox(), LookOsLinux(), LookShellBrowser()),
    look_of(LookAlwaysFluent(), LookEngineGecko(), LookBrandFirefox(), LookOsLinux(), LookShellBrowser()),
    look_of(LookAsDevice(), LookEngineUnexpected(), LookBrandUnexpected(), LookOsWindows(), LookShellBrowser()))

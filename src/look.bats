(* look -- which look the page wears: Material, Apple's HIG, GNOME's Adwaita or Windows' Fluent, chosen from
   what bridge reads of the platform and the reader's Design setting
   (quire#688, quire#1334, quire#1434, quire#1433, keyword: platform look) *)

(* The rule is the table in `look_of`, quire#688's rows: the app shell (a
   WebView of Android, a WKWebView of iOS) and anything bridge cannot tell is
   Material; in a browser, iOS and iPadOS are HIG in Safari (and in a WebKit
   browser with no brand of its own) and Material in Chrome, Edge and Firefox
   there, which draw with WebKit but are the brands of the owner's rows
   (\"Chrome / Chromium (any OS)\", \"Firefox on any other OS\"), a Mac is HIG
   in Safari (WebKit) and Firefox (Gecko) and Material in Chrome (Blink);
   Windows is Fluent in every browser (quire#1433: the system decides, as in
   Flutter's TargetPlatform and Qt's default style, and Chromium draws its own
   scrollbars there in Fluent; quire#688 has the decision); the rest is
   Material. No row is Adwaita: a browser says the system is Linux and
   never that its desktop is GNOME, so Adwaita is the reader's choice alone.
   The reader's Design setting (Device, Material, Apple, Adwaita, Fluent) is look_of's first argument, so the setting is one more column of the one
   table, not a second place that decides. The look is a typed value matched
   with case+, so a platform with no look does not type-check. Only the
   choice is made here: the looks' own rules are look_rules.bats'
   (quire#1335, quire#1434, quire#1433). *)

#target wasm begin

#include "share/atspre_staload.hats"

staload "ui.sats"
staload PL = "wasm.bats-packages.dev/bridge/src/platform.sats"

(* The looks *)
#pub datatype look = Material | Hig | Adwaita | Fluent

(* What bridge read, without the texts it keeps for the unexpected: a look
   needs only which case it was *)
#pub datatype look_engine =
  | LookEngineBlink
  | LookEngineWebKit
  | LookEngineGecko
  | LookEngineUnexpected

#pub datatype look_os =
  | LookOsAndroid
  | LookOsIos
  | LookOsIpadOs
  | LookOsMacOs
  | LookOsWindows
  | LookOsLinux
  | LookOsChromeOs
  | LookOsUnexpected

#pub datatype look_shell =
  | LookShellBrowser
  | LookShellApp
  | LookShellWebView
  | LookShellUnexpected

(* The browser's brand, as bridge reads it from the user agent's tokens
   (CriOS/ is Chrome, FxiOS/ is Firefox, EdgiOS/ is Edge), which the engine
   cannot say: every browser on an iPhone is WebKit *)
#pub datatype look_brand =
  | LookBrandChrome
  | LookBrandFirefox
  | LookBrandSafari
  | LookBrandEdge
  | LookBrandUnexpected

(* What the reader chose in Settings, Design: the device's look (the
   table), or one look whatever the device *)
#pub datatype look_choice = LookAsDevice | LookAlwaysMaterial | LookAlwaysHig | LookAlwaysAdwaita | LookAlwaysFluent

(* WebKit on an iPhone or an iPad, by brand: Chrome, Edge and Firefox are the
   owner's rows of those brands (Material on any OS, Firefox on any OS but
   macOS), and Safari, or a WebKit browser with no brand bridge knows, is the
   table's \"Safari / WebKit\" row: HIG (quire#688) *)
fn _webkit_mobile_look (brand: look_brand): look =
  case+ brand of
  | LookBrandChrome() => Material()
  | LookBrandFirefox() => Material()
  | LookBrandSafari() => Hig()
  | LookBrandEdge() => Material()
  | LookBrandUnexpected() => Hig()

(* An iPhone or an iPad: the engine, and for WebKit (every iOS browser) the
   brand. An engine read as Blink or Gecko there is Material, the brand's
   own row of the owner's table, and one nobody knows is Material *)
fn _apple_mobile_look (engine: look_engine, brand: look_brand): look =
  case+ engine of
  | LookEngineBlink() => Material()
  | LookEngineWebKit() => _webkit_mobile_look(brand)
  | LookEngineGecko() => Material()
  | LookEngineUnexpected() => Material()

(* A Mac: Safari (WebKit) and Firefox (Gecko) are HIG, Chrome and the other
   Blink browsers are Material; an engine nobody knows is Material *)
fn _mac_look (engine: look_engine): look =
  case+ engine of
  | LookEngineBlink() => Material()
  | LookEngineWebKit() => Hig()
  | LookEngineGecko() => Hig()
  | LookEngineUnexpected() => Material()

(* A page in a browser: the system and, on Apple's systems, the engine *)
fn _browser_look (engine: look_engine, brand: look_brand, os: look_os): look =
  case+ os of
  | LookOsAndroid() => Material()
  | LookOsIos() => _apple_mobile_look(engine, brand)
  | LookOsIpadOs() => _apple_mobile_look(engine, brand)
  | LookOsMacOs() => _mac_look(engine)
  | LookOsWindows() => Fluent()
  | LookOsLinux() => Material()
  | LookOsChromeOs() => Material()
  | LookOsUnexpected() => Material()

(* The device's look: every shell and every browser's system written out *)
fn _device_look (engine: look_engine, brand: look_brand, os: look_os, shell: look_shell): look =
  case+ shell of
  | LookShellBrowser() => _browser_look(engine, brand, os)
  | LookShellApp() => Material()
  | LookShellWebView() => Material()
  | LookShellUnexpected() => Material()

(* The look: the whole table, the reader's choice first, no wildcard
   anywhere in it, so a new case is a compile error here *)
#pub fn look_of (choice: look_choice, engine: look_engine, brand: look_brand, os: look_os, shell: look_shell): look

implement look_of (choice, engine, brand, os, shell) =
  case+ choice of
  | LookAsDevice() => _device_look(engine, brand, os, shell)
  | LookAlwaysMaterial() => Material()
  | LookAlwaysHig() => Hig()
  | LookAlwaysAdwaita() => Adwaita()
  | LookAlwaysFluent() => Fluent()

(* The root's data-look: the look as a word *)
#pub fn look_name (the_look: look): [name_len:pos | name_len < 256] string name_len

implement look_name (the_look) =
  case+ the_look of
  | Material() => "material"
  | Hig() => "hig"
  | Adwaita() => "adwaita"
  | Fluent() => "fluent"

fn _engine_class (engine: $PL.engine_reading): look_engine =
  case+ engine of
  | ~$PL.EngineBlink() => LookEngineBlink()
  | ~$PL.EngineWebKit() => LookEngineWebKit()
  | ~$PL.EngineGecko() => LookEngineGecko()
  | ~$PL.EngineUnexpected(_, fact) => let
      val () = $PL.platform_fact_free(fact)
    in LookEngineUnexpected() end

fn _brand_class (brand: $PL.brand_reading): look_brand =
  case+ brand of
  | ~$PL.BrandChrome() => LookBrandChrome()
  | ~$PL.BrandFirefox() => LookBrandFirefox()
  | ~$PL.BrandSafari() => LookBrandSafari()
  | ~$PL.BrandEdge() => LookBrandEdge()
  | ~$PL.BrandUnexpected(_, fact) => let
      val () = $PL.platform_fact_free(fact)
    in LookBrandUnexpected() end

fn _os_class (os: $PL.os_reading): look_os =
  case+ os of
  | ~$PL.OsAndroid() => LookOsAndroid()
  | ~$PL.OsIos() => LookOsIos()
  | ~$PL.OsIpadOs() => LookOsIpadOs()
  | ~$PL.OsMacOs() => LookOsMacOs()
  | ~$PL.OsWindows() => LookOsWindows()
  | ~$PL.OsLinux() => LookOsLinux()
  | ~$PL.OsChromeOs() => LookOsChromeOs()
  | ~$PL.OsUnexpected(_, agent, agent_platform, navigator_platform, touch) => let
      val () = $PL.platform_fact_free(agent)
      val () = $PL.platform_fact_free(agent_platform)
      val () = $PL.platform_fact_free(navigator_platform)
      val () = $PL.platform_fact_free(touch)
    in LookOsUnexpected() end

fn _shell_class (shell: $PL.shell_reading): look_shell =
  case+ shell of
  | ~$PL.ShellBrowser() => LookShellBrowser()
  | ~$PL.ShellApp(_) => LookShellApp()
  | ~$PL.ShellWebView() => LookShellWebView()
  | ~$PL.ShellUnexpected(_, fact) => let
      val () = $PL.platform_fact_free(fact)
    in LookShellUnexpected() end

(* The look of the page it runs in, for the reader's choice. With no
   navigator each read of bridge comes back as its own Unexpected (bridge's
   platform_fact catches the throw and says it), so the table answers
   Material. The platform is read again at each call: a few of navigator's
   values, at a change of the settings *)
fn _look_read (choice: look_choice): look =
  case+ $PL.platform_read() of
  | ~$PL.PlatformIs(engine, os, shell) =>
    look_of(choice, _engine_class(engine), _brand_class($PL.platform_brand()), _os_class(os), _shell_class(shell))

(* The look shown: the root says it (data-look), and the rules of a look are
   written against it. A data attribute and not a class: the root's class is
   the theme's, written whole at each change of the theme (settings.bats,
   _apply_theme), and the look is not the theme's to know. The look shown is
   answered, for the structure it stands the controls in (look_structure.bats) *)
#pub fn look_show (choice: look_choice): look

implement look_show (choice) = let
  val worn = _look_read(choice)
  val () = ui_attr("bats-root", ALook, look_name(worn))
in worn end

(* fixture: look-of *)

end (* #target wasm *)

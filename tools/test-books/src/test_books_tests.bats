(* test_books_tests: the bytes of the files made from dictionaries.json; each expected text is what e2e/create-stardict.js wrote for the
   same dictionary before it was removed, but a .dict.dz's, whose chunks were checked with zlib (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use file as F
#use list as L
#use process as P
#use result as R

staload "text.sats"
staload "files.sats"
staload "descriptions.sats"
staload "stardict.sats"
staload "make_books.sats"
staload "blob.sats"
staload "hex_cases.sats"

$UNITTEST.run begin

fn part_is {hn:nat} (d: !dictionary, p: part, hex: string hn): bool = let
  val r = $B.sized_rope_create()
  val () = put_part(r, d, p)
in blob_is(blob_of_rope(r), hex) end

(* Whether the file of the dictionary of that directory is the hexadecimal text (test books) *)
fun found_is {k:nat}{dn,hn:nat} .<k>. (ds: !dictionaries(k), directory: string dn, p: part, hex: string hn): bool =
  case+ ds of
  | DictionariesNil() => false
  | DictionariesCons(d, rest) => let
      val named = (case+ d of
        | Dictionary(at, _, _, _, _, _, _, _) => text_is(at, directory)): bool
    in if named then part_is(d, p, hex) else found_is(rest, directory, p, hex) end

(* bats test runs in tools/test-books, so the root of quire is two directories up (test books) *)
fn described_is {dn,hn:nat} (directory: string dn, p: part, hex: string hn): bool =
  case+ read_dictionaries("../../") of
  | ~DictionariesNotThere() => false
  | ~DictionariesThere(ds) => let
      val same = found_is(ds, directory, p, hex)
      val () = dictionaries_free(ds)
    in same end

fn text_of {sn:nat | sn <= 524288} (s: string sn): text = let
  val b = $B.create()
  val () = $B.bput(b, s)
  val @(a, n) = $B.into_arr(b)
in Text(a, n) end

(* A dictionary of one entry and a synonym that leads to it (test books) *)
fn small {an:nat | an <= 524288} (article: string an, zipped: bool): dictionary =
  Dictionary(text_of("small"), text_of("Small"), text_of("m"), zipped, text_empty(), text_empty(),
    Pcons(text_of("apple"), text_of(article), Pnil()), SynonymsCons(text_of("apples"), 0, SynonymsNil()))

(* the headwords, "Ephemeral" before "ephemeral", with where each article is (test books) *)
fn test_index_sorted (): bool =
  described_is("pocket-english", IdxPart(),
    "6170706c65000000000000000007636f6c6f72000000000700000038457068656d6572616c000000003f00000028657068656d6572616c000000006700000019736572656e6469706974790000000080000000207a6562726100000000a000000010")

(* the articles, in the order of their headwords (test books) *)
fn test_articles_in_order (): bool =
  described_is("pocket-english", DictPart(),
    "612066727569747468652070726f7065727479206f66207265666c656374696e67206c69676874206f662061206365727461696e20776176656c656e677468746865206361706974616c697365642068656164776f72643a2061206272616e64206f66207465616c617374696e67206120766572792073686f72742074696d6561206861707079206163636964656e740a666f756e64206279206368616e636561207374726970656420616e696d616c")

(* a synonym, with the place of its headword (test books) *)
fn test_synonym_place (): bool =
  described_is("pocket-english", SynPart(),
    "636f6c6f75720000000001")

(* the .ifo, the .idx's true size in it (test books) *)
fn test_head (): bool =
  described_is("pocket-english", IfoPart(),
    "5374617244696374277320646963742069666f2066696c650a76657273696f6e3d322e342e320a626f6f6b6e616d653d506f636b657420456e676c6973680a776f7264636f756e743d360a73796e776f7264636f756e743d310a69647866696c6573697a653d39380a73616d657479706573657175656e63653d6d0a6465736372697074696f6e3d4d61646520666f7220746865206532652074657374730a")

(* the .ifo that says another size of the .idx (test books) *)
fn test_head_wrong_index_size (): bool =
  described_is("pocket-english-wrong-index-size", IfoPart(),
    "5374617244696374277320646963742069666f2066696c650a76657273696f6e3d322e342e320a626f6f6b6e616d653d506f636b657420456e676c6973680a776f7264636f756e743d360a73796e776f7264636f756e743d310a69647866696c6573697a653d31323334350a73616d657479706573657175656e63653d6d0a6465736372697074696f6e3d4d61646520666f7220746865206532652074657374730a")

(* the .ifo that says idxoffsetbits (test books) *)
fn test_head_wide_offsets (): bool =
  described_is("pocket-english-wide-offsets", IfoPart(),
    "5374617244696374277320646963742069666f2066696c650a76657273696f6e3d322e342e320a626f6f6b6e616d653d506f636b657420456e676c6973680a776f7264636f756e743d360a73796e776f7264636f756e743d310a69647866696c6573697a653d39380a6964786f6666736574626974733d36340a73616d657479706573657175656e63653d6d0a6465736372697074696f6e3d4d61646520666f7220746865206532652074657374730a")

(* articles of 253 bytes, not all ASCII, in four chunks (test books) *)
fn test_dictzip_chunks (): bool =
  described_is("petit-larousse", DictPart(),
    "1f8b080c000000000203120052410e000100400004004600470047003f00746573742e6469637400b249b24bce482cb1d14fb2b3492ab22bcd5348cccbcc4dccb129b0b349b2cb4dcc2ccecfb3d14fb253b0c9b4cbd34bd3b3d1cfb4b3d12fb0b329b00bcd4b554801000000ffff4acd4d2d2d4a55504bcc2db05628cd5348cbaf4c2dd251c83fbc5321473d3f4f21233129b3245521fff04e851cf5fc3c858cc4a4cc925485fcc33b1572d4f3f31400000000ffffca484cca2c4955c83fbc5321473d3f4f21233129b3245521fff04e851cf5fc3c858cc4a4cc925485fcc33b1572d4f3f314321293324b5215f20fef54c851cfcf5300000000ffffcb484cca2c4955c83fbc5321473d3f4f21233129b32455c146bfc0ce2625b3cc2e2c3fb34821b1b4b838532d2fa9b8c0da4a21273f3db3d8463f25b3cc0e0000000000fd000000")

(* a last chunk that is full: one chunk, and it ends the stream (test books) *)
fn test_dictzip_full_last_chunk (): bool = let
  val d = small("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", true)
  val same = part_is(d, DictPart(),
    "1f8b080c0000000002030c00524108000100400001004200746573742e64696374003330343236313533b7b04c4c4a4e494d3330343236313533b7b04c4c4a4e494d3330343236313533b7b04c4c4a4e494d3330343236313533b7b04c4c4a4e494d03000000000040000000")
  val () = dictionary_free(d)
in same end

(* no bytes at all are still one chunk (test books) *)
fn test_dictzip_empty (): bool = let
  val d = small("", true)
  val same = part_is(d, DictPart(),
    "1f8b080c0000000002030c00524108000100400001000200746573742e646963740003000000000000000000")
  val () = dictionary_free(d)
in same end

(* A dictionary "small" of the headwords apple and plum whose synonym leads to target (test books) *)
fn described {tn:nat | tn <= 1000} (target: string tn): dictionaries_read = let
  val b = $B.create()
  val () = $B.bput(b, "{\"about\":\"\",\"dictionaries\":[{\"directory\":\"small\",\"name\":\"Small\",\"form\":\"m\",\"articles\":\"plain\",\"index_size\":\"\",\"offset_bits\":\"\",\"entries\":[[\"plum\",\"b\"],[\"apple\",\"a\"]],\"synonyms\":[[\"form\",\"")
  val () = $B.bput(b, target)
  val () = $B.bput(b, "\"]]}]}")
  val @(a, n) = $B.into_arr(b)
  val @(frozen, borrowed) = $A.freeze<byte>(a)
  val @(src, after) = $A.borrow_split<byte>(frozen, borrowed, n)
  val read = dictionaries_of_json(src, n)
  val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, src, after))
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in read end

fn is_led_second {tn:nat | tn <= 1000} (target: string tn): bool =
  case+ described(target) of
  | ~DictionariesRead(ds) => let
      val same = found_is(ds, "small", SynPart(), "666f726d0000000001")
      val () = dictionaries_free(ds)
    in same end
  | ~SynonymLeadsNowhere(directory) => let val () = text_free(directory) in false end
  | ~DictionariesNotRead() => false

fn is_refused {tn:nat | tn <= 1000} (target: string tn): bool =
  case+ described(target) of
  | ~DictionariesRead(ds) => let val () = dictionaries_free(ds) in false end
  | ~SynonymLeadsNowhere(directory) => let
      val named = text_is(directory, "small")
      val () = text_free(directory)
    in named end
  | ~DictionariesNotRead() => false

fn test_synonym_of_no_headword_is_refused (): bool = is_led_second("plum") && is_refused("pear")

(* The path of a name in the nested run test's root, a directory of its own that ends in a slash (keyword: nested run) *)
fn run_path {rn,dn:nat} (root: string rn, name: string dn): path_made = let
  val empty = text_empty()
  val path = path_of(root, name, empty, "")
  val () = text_free(empty)
in path end

fn root_removed {rn:nat} (root: string rn): bool =
  case+ run_path(root, "") of
  | ~PathTooLong() => false
  | ~PathMade(a, n) => let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val removed = $F.file_remove_tree(borrowed, n)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ removed of
      | ~$F.TreeRemoved(_) => true
      | ~$F.TreeAbsent() => true
      | ~$F.TreeRefused(_) => false
      | ~$F.TreeFailed(_) => false
      | ~$F.TreeLeftMounts(_, _) => false
      | ~$F.TreeLeftSome(_, _, _, _) => false
    end

fn directory_made {rn,dn:nat} (root: string rn, name: string dn): bool = let
  val path = run_path(root, name)
  val made = make_directory(path)
  val () = path_free(path)
in
  case+ made of
  | ~DirectoryThere() => true
  | ~DirectoryNotMade(_) => false
end

(* The root's tools/test-books is this directory, so a run there reads the same descriptions (nested run) *)
fn descriptions_linked {rn:nat} (root: string rn): bool =
  case+ run_path(root, "tools/test-books") of
  | ~PathTooLong() => false
  | ~PathMade(a, n) => let
      val @(at_frozen, at_borrowed) = $A.freeze<byte>(a)
      var b = $B.create()
      val () = $B.bput(b, "../../..")
      val @(target, _) = $B.into_arr(b)
      val @(frozen, borrowed) = $A.freeze<byte>(target)
      val @(up, after) = $A.borrow_split<byte>(frozen, borrowed, 8)
      val linked = $F.file_symlink(up, 8, at_borrowed, n)
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, up, after))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = $A.drop<byte>(at_frozen, at_borrowed)
      val () = $A.free<byte>($A.thaw<byte>(at_frozen))
    in
      case+ linked of
      | ~$F.SymlinkMade() => true
      | ~$F.SymlinkFailed(_) => false
    end

fn opened {rn,dn:nat} (root: string rn, name: string dn, access: $F.access, opening: $F.opening): $R.result($F.fd, $F.io_error) =
  case+ run_path(root, name) of
  | ~PathTooLong() => $R.err($F.InvalidFilename())
  | ~PathMade(a, n) => let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val fd = $F.file_open(borrowed, n, access, opening, 420)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in fd end

fn closed (fd: $F.fd): void = $R.discard<int><$F.io_error>($F.file_close(fd))

fn word {sn:nat | sn <= 1024} (s: string sn, rest: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val @(a, n) = $B.into_arr(b)
in $L.list_vt_cons(@(a, n), rest) end

(* Whether find, given the root's books and what to do with them, ended well; what it printed is in the root's file "found" (nested run) *)
fn find_ended {rn:nat | rn <= 1024} (root: string rn, what: $L.listv($P.arg_entry)): bool = let
  var b = $B.create()
  val () = $B.bput(b, root)
  val () = $B.bput(b, "dist/made-books")
  val @(a, n) = $B.into_arr(b)
  val argv = word("find", $L.list_vt_cons(@(a, n), word("-type", word("f", what))))
in
  case+ opened(root, "found", $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(_) => let
      fun entries_free {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
        case+ xs of
        | ~$L.list_vt_nil() => ()
        | ~$L.list_vt_cons(x, rest) => let
            val @(a, _) = x
            val () = $A.free<byte>(a)
          in entries_free(rest) end
      val () = entries_free(argv)
    in false end
  | ~$R.ok(out) => let
      val (nul | program) = $P.path_of_string_proved("find")
      val @(frozen, borrowed) = $A.barr_freeze(program)
      val started = $P.spawn_inherit_env_unreaped(nul | borrowed, argv, $P.dev_null(), $P.inherit_fd(out), $P.inherit())
      val () = $A.cborrow_drop(frozen, borrowed)
      val () = $A.barr_free($A.barr_thaw(frozen))
    in
      case+ started of
      | ~$R.err(_) => false
      | ~$R.ok(child) => let
          val+ ~$P.spawned_mk(c, i, o, e) = child
          val () = $P.pipe_end_close(i)
          val () = $P.pipe_end_close(o)
          val () = $P.pipe_end_close(e)
        in
          case+ $P.unreaped_wait(c) of
          | ~$P.child_exited(status) => status = 0
          | ~$P.child_signaled(_) => false
          | ~$P.child_wait_failed(_) => false
          | ~$P.child_wait_unexpected(_) => false
        end
    end
end

(* Every book's time of writing is set to 2000, so a write of any one shows, whatever bytes it writes (nested run) *)
fn books_aged {rn:nat | rn <= 1024} (root: string rn): bool =
  find_ended(root, word("-exec", word("touch", word("-t", word("200001010000", word("{}", word("+", $L.list_vt_nil())))))))

(* Which books were written since they were aged: none, those printed, or find could not say (nested run) *)
datavtype written_books =
  | NoneWritten of ()
  | SomeWritten of text
  | NotListed of ()

fn books_written {rn:nat | rn <= 1024} (root: string rn): written_books =
  if ~find_ended(root, word("-mtime", word("-3650", $L.list_vt_nil()))) then NotListed()
  else let
    val path = run_path(root, "found")
    val found = read_whole(path)
    val () = path_free(path)
  in
    case+ found of
    | ~WholeNotRead(_) => NotListed()
    | ~WholeRead(a, n) => if n > 0 then SomeWritten(Text(a, n)) else let val () = $A.free<byte>(a) in NoneWritten() end
  end

fn some_written {rn:nat | rn <= 1024} (root: string rn): bool =
  case+ books_written(root) of
  | ~NoneWritten() => false
  | ~SomeWritten(names) => let val () = text_free(names) in true end
  | ~NotListed() => false

fn none_written {rn:nat | rn <= 1024} (root: string rn): bool =
  case+ books_written(root) of
  | ~NoneWritten() => true
  | ~SomeWritten(names) => let
      val () = print_string("the nested run wrote:\n")
      val () = text_print(names)
      val () = text_free(names)
    in false end
  | ~NotListed() => false

(* Reads at most m bytes more of the book: against the hexadecimal text from at; a failed read has other bytes (nested run) *)
fn read_on {m:pos | m <= 64}{hn:nat}{h:nat} (fd: !$F.fd, m: int m, hex: string hn, at: int h): hex_same = let
  val buf = $A.alloc<byte>(m)
in
  case+ $F.file_read(fd, buf, m) of
  | ~$R.err(_) => let val () = $A.free<byte>(buf) in OtherHex() end
  | ~$R.ok(k) => let
      val next = hex_same_bytes(buf, k, hex, at)
      val () = $A.free<byte>(buf)
    in next end
end

fn ends_at (read: hex_same, n: int): bool =
  case+ read of
  | ~HexUpTo(e) => e = n
  | ~OtherHex() => false

(* An outer run has read 5 of the 11 bytes of a book and holds it open while a nested run makes every book: no book is written, and the
   outer run reads the other 6 and then the end, as does a run that opens the book after (nested run) *)
fn held_read_is_whole {rn:nat | rn <= 1024} (root: string rn): bool = let
  val name = "dist/made-books/pocket-english/test.syn"
  val hex = "636f6c6f75720000000001"
in
  case+ opened(root, name, $F.ReadOnly(), $F.OpenExisting()) of
  | ~$R.err(_) => false
  | ~$R.ok(outer) => let
      val held = read_on(outer, 5, hex, 0)
      val made = make_books(root)
      val untouched = none_written(root)
      val rest = (case+ held of
        | ~HexUpTo(at) => if at = 10 then read_on(outer, 64, hex, at) else OtherHex()
        | ~OtherHex() => OtherHex()): hex_same
      val rest_read = ends_at(rest, 22)
      val () = closed(outer)
      val again = (case+ opened(root, name, $F.ReadOnly(), $F.OpenExisting()) of
        | ~$R.err(_) => OtherHex()
        | ~$R.ok(later) => let
            val all = read_on(later, 64, hex, 0)
            val () = closed(later)
          in all end): hex_same
      val again_read = ends_at(again, 22)
    in made && untouched && rest_read && again_read end
end

fn test_nested_run_leaves_a_held_book (): bool = let
  val root = "dist/nested-run/"
  val outer_made = root_removed(root) && directory_made(root, "tools") && descriptions_linked(root) && make_books(root)
  (* the books just made are seen as written, so "none" below is not find's silence (nested run) *)
  val seen = outer_made && some_written(root)
  val whole = seen && books_aged(root) && none_written(root) && held_read_is_whole(root)
  val cleaned = root_removed(root)
in whole && cleaned end

end

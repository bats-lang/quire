(* A failed reopen with the empty file left out: it would reach the reader as no notice of its own (quire#1448) *)
fn _static_reopen_said {c:int | 2 <= c; c <= 10} (opening: book_opening(c)): reopen_failure(c) =
  case+ opening of
  | BookNotStored() => BookFileLost()
  | BookNoContainer() => StoredNoContainer()
  | BookSplitArchive() => StoredSplit()
  | BookOtherCompression() => StoredCompression()
  | BookContainerNotRead() => StoredContainerDamaged()
  | BookNoPackagePath() => StoredNoPackagePath()
  | BookNoPackage() => StoredNoPackage()
  | BookPackageNotRead() => StoredPackageDamaged()

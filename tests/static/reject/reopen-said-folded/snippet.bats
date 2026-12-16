(* A stored file of size 0 said as a file not stored, two outcomes folded into one notice (quire#1448) *)
fn _static_reopen_said {c:int | 2 <= c; c <= 10} (opening: book_opening(c)): reopen_failure(c) =
  case+ opening of
  | BookNotStored() => BookFileLost()
  | BookFileEmpty() => BookFileLost()
  | BookNoContainer() => StoredNoContainer()
  | BookSplitArchive() => StoredSplit()
  | BookOtherCompression() => StoredCompression()
  | BookContainerNotRead() => StoredContainerDamaged()
  | BookNoPackagePath() => StoredNoPackagePath()
  | BookNoPackage() => StoredNoPackage()
  | BookPackageNotRead() => StoredPackageDamaged()

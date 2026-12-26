(* A proof that the stored library is read, made without waiting for it: a book
   added then is in the library the read then replaces (quire#1525) *)
fn _static_early {file_size:nat} (book_file: $BF.infile(file_size), file_size: int file_size): $P.promise(import_outcome, $P.Chained) =
  _import_into(BooksReadProof() | book_file, file_size, AskReader())

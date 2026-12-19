;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Offline Flat Pointer-Free Gambit `___PERM` `.o1` Vocab Atlas Cartridge
;;; Builder & Zero-Copy Loader (`dev/tools/vocab-perm-cartridge.ss`).
;;;
;;; Four Iron Laws for Actor-Fanout Static Image Memory Binding:
;;;   1. Zero Pointer Graph (Zero `dyld` ASLR Relocation Avalanche):
;;;      Flattens the entire vocabulary, UTF-8 byte-phase table, open-addressed
;;;      BPE index, and first-byte DFA CSR into 6 pointer-free homogeneous numeric
;;;      vectors (`u8vector`/`u32vector`/`u64vector`) placed in read-only
;;;      `__TEXT,__const` / `.rodata` — only 6 base pointers total.
;;;   2. Bypass `gsc` Large-Literal C AST Wall:
;;;      Emits raw binary blobs + `.incbin` assembly (`.S`) + a tiny ~40-line
;;;      Gambit `.scm` stub with compile-time `_Static_assert` ABI header guards,
;;;      compiling multi-megabyte 248K-token cartridges in `< 0.5 s`.
;;;   3. Strict 60-Bit Fixnum Encoding:
;;;      Validates every `u64` open-addressed hash slot `< 2^52 < 2^60` before
;;;      emission so `##u64vector-ref` NEVER allocates a Bignum (`0 B/op`).
;;;   4. Process-Lifetime Immutable Contract:
;;;      Strictly session-invariant vocab/phase/index artifacts; dynamic mutable
;;;      slabs and GPU-mapped DMA buffers remain in singleton `still` / `mmap`.

(import (only-in :std/misc/process run-process)
        (only-in :std/os/pid getpid)
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer)

(export
  +gambit-perm-tag+
  +gambit-subtype-u8vector+
  +gambit-subtype-u32vector+
  +gambit-subtype-u64vector+
  (struct-out perm-cartridge-build-report)
  gambit-perm-header-word
  build-perm-vocab-cartridge-o1
  build-perm-vocab-cartridge-from-hf-json
  load-perm-vocab-cartridge-o1)

(def +gambit-perm-tag+         6)
(def +gambit-subtype-u8vector+  21)
(def +gambit-subtype-u32vector+ 25)
(def +gambit-subtype-u64vector+ 28)

(defstruct perm-cartridge-build-report
  ((o1-path             : :string)
   (o1-bytes            : :fixnum)
   (vocab-size          : :fixnum)
   (max-tok-len         : :fixnum)
   (blob-total-bytes    : :fixnum)
   (pointer-free-arrays : :fixnum)
   (write-ms            : :flonum)
   (assemble-ms         : :flonum)
   (compile-ms          : :flonum)
   (total-ms            : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#perm-cartridge-build-report)

(def (gambit-perm-header-word (byte-len : :fixnum) (subtype : :fixnum))
  (+ (arithmetic-shift byte-len 8)
     (arithmetic-shift subtype 3)
     +gambit-perm-tag+))

(def (%now-ms)
  (* 1000.0 (time->seconds (current-time))))

(def (%write-u8vec-file (path : :string) (v : :u8vector))
  (call-with-output-file path
    (lambda (port)
      (let ((n (##u8vector-length v)))
        (when (fx> n 0)
          (write-subu8vector v 0 n port))))))

(def (%write-u32vec-le-file (path : :string) (v : :u32vector))
  (let* ((n   (##u32vector-length v))
         (buf (make-u8vector (fx* n 4) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((val (##u32vector-ref v i))
            (off (fx* i 4)))
        (##u8vector-set! buf off          (fxand val #xFF))
        (##u8vector-set! buf (fx+ off 1)  (fxand (fxarithmetic-shift-right val 8) #xFF))
        (##u8vector-set! buf (fx+ off 2)  (fxand (fxarithmetic-shift-right val 16) #xFF))
        (##u8vector-set! buf (fx+ off 3)  (fxand (fxarithmetic-shift-right val 24) #xFF))))
    (%write-u8vec-file path buf)))

(def (%write-u64vec-le-file (path : :string) (v : :u64vector))
  (let* ((n   (##u64vector-length v))
         (buf (make-u8vector (fx* n 8) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((val (##u64vector-ref v i))
            (off (fx* i 8)))
        (##u8vector-set! buf off         (fxand val #xFF))
        (##u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right val 8) #xFF))
        (##u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right val 16) #xFF))
        (##u8vector-set! buf (fx+ off 3) (fxand (fxarithmetic-shift-right val 24) #xFF))
        (##u8vector-set! buf (fx+ off 4) (fxand (fxarithmetic-shift-right val 32) #xFF))
        (##u8vector-set! buf (fx+ off 5) (fxand (fxarithmetic-shift-right val 40) #xFF))
        (##u8vector-set! buf (fx+ off 6) (fxand (fxarithmetic-shift-right val 48) #xFF))
        (##u8vector-set! buf (fx+ off 7) (fxand (fxarithmetic-shift-right val 56) #xFF))))
    (%write-u8vec-file path buf)))

(def (%emit-asm-blob port (sym : :string) (byte-len : :fixnum) (subtype : :fixnum) (bin-path : :string))
  (let ((hd (gambit-perm-header-word byte-len subtype)))
    (display ".balign 16\n" port)
    (display "#ifdef __APPLE__\n" port)
    (display (string-append ".globl _" sym "\n_" sym ":\n") port)
    (display "#else\n" port)
    (display (string-append ".globl " sym "\n" sym ":\n") port)
    (display "#endif\n" port)
    (display (string-append ".quad " (number->string hd) "\n") port)
    (if (fx> byte-len 0)
      (display (string-append ".incbin \"" bin-path "\"\n") port)
      (display ".quad 0\n" port))))

(def (%emit-cartridge-asm (asm-path : :string) (prefix : :string) blob-specs)
  (call-with-output-file asm-path
    (lambda (port)
      (display "/* Auto-generated pointer-free Gambit ___PERM static blobs */\n" port)
      (display "#ifdef __APPLE__\n" port)
      (display ".section __TEXT,__const\n" port)
      (display "#else\n" port)
      (display ".section .rodata\n" port)
      (display "#endif\n" port)
      (for-each
        (lambda (spec)
          (%emit-asm-blob port
                          (string-append prefix "_" (car spec))
                          (cadr spec)
                          (caddr spec)
                          (cadddr spec)))
        blob-specs)
      (display ".balign 16\n" port))))

(def (%emit-cartridge-scm (scm-path : :string)
                          (prefix : :string)
                          (vocab-size : :fixnum)
                          (max-tok-len : :fixnum)
                          (b-bytes : :fixnum)
                          (b-offs : :fixnum)
                          (b-phase : :fixnum)
                          (b-slots : :fixnum)
                          (b-coffs : :fixnum)
                          (b-cids : :fixnum))
  (let ((s-bytes (string-append prefix "_vocab_bytes"))
        (s-offs  (string-append prefix "_vocab_offs"))
        (s-phase (string-append prefix "_phase_table"))
        (s-slots (string-append prefix "_bpe_hash_slots"))
        (s-coffs (string-append prefix "_csr_offs"))
        (s-cids  (string-append prefix "_csr_ids")))
    (call-with-output-file scm-path
      (lambda (port)
        (display "(c-declare #<<END-C\n" port)
        (display "#include <stddef.h>\n" port)
        (display (string-append
                   "_Static_assert(___MAKE_HD(" (number->string b-bytes)
                   "UL, ___sU8VECTOR, ___PERM) == "
                   (number->string (gambit-perm-header-word b-bytes +gambit-subtype-u8vector+))
                   "UL, \"vocab_bytes PERM header mismatch\");\n") port)
        (display (string-append
                   "_Static_assert(___MAKE_HD(" (number->string b-offs)
                   "UL, ___sU32VECTOR, ___PERM) == "
                   (number->string (gambit-perm-header-word b-offs +gambit-subtype-u32vector+))
                   "UL, \"vocab_offs PERM header mismatch\");\n") port)
        (display (string-append
                   "_Static_assert(___MAKE_HD(" (number->string b-phase)
                   "UL, ___sU8VECTOR, ___PERM) == "
                   (number->string (gambit-perm-header-word b-phase +gambit-subtype-u8vector+))
                   "UL, \"phase_table PERM header mismatch\");\n") port)
        (display (string-append
                   "_Static_assert(___MAKE_HD(" (number->string b-slots)
                   "UL, ___sU64VECTOR, ___PERM) == "
                   (number->string (gambit-perm-header-word b-slots +gambit-subtype-u64vector+))
                   "UL, \"bpe_hash_slots PERM header mismatch\");\n") port)
        (display (string-append
                   "_Static_assert(___MAKE_HD(" (number->string b-coffs)
                   "UL, ___sU32VECTOR, ___PERM) == "
                   (number->string (gambit-perm-header-word b-coffs +gambit-subtype-u32vector+))
                   "UL, \"csr_offs PERM header mismatch\");\n") port)
        (display (string-append
                   "_Static_assert(___MAKE_HD(" (number->string b-cids)
                   "UL, ___sU32VECTOR, ___PERM) == "
                   (number->string (gambit-perm-header-word b-cids +gambit-subtype-u32vector+))
                   "UL, \"csr_ids PERM header mismatch\");\n") port)
        (display (string-append "extern const ___WORD " s-bytes "[];\n") port)
        (display (string-append "extern const ___WORD " s-offs  "[];\n") port)
        (display (string-append "extern const ___WORD " s-phase "[];\n") port)
        (display (string-append "extern const ___WORD " s-slots "[];\n") port)
        (display (string-append "extern const ___WORD " s-coffs "[];\n") port)
        (display (string-append "extern const ___WORD " s-cids  "[];\n") port)
        (display "END-C\n)\n" port)
        (display (string-append
                   "(define %k-vb ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                   s-bytes "));\")))\n") port)
        (display (string-append
                   "(define %k-vo ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                   s-offs "));\")))\n") port)
        (display (string-append
                   "(define %k-pt ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                   s-phase "));\")))\n") port)
        (display (string-append
                   "(define %k-bs ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                   s-slots "));\")))\n") port)
        (display (string-append
                   "(define %k-co ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                   s-coffs "));\")))\n") port)
        (display (string-append
                   "(define %k-ci ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                   s-cids "));\")))\n") port)
        (display (string-append
                   "(define *kontinuum-last-perm-vocab-tuple* (vector "
                   (number->string vocab-size) " "
                   (number->string max-tok-len)
                   " %k-vb %k-vo %k-pt %k-bs %k-co %k-ci))\n") port)))))

(def (%default-gsc-bin)
  (let ((gsc-in-home (path-expand "bin/gsc" (gerbil-home))))
    (if (file-exists? gsc-in-home) gsc-in-home "gsc")))

(def (%safe-delete-file path)
  (when (file-exists? path)
    (with-catch (lambda (_e) (void)) (lambda () (delete-file path)))))

(def (build-perm-vocab-cartridge-o1 (atlas : flat-vocab-atlas)
                                    (out-o1-path : :string)
                                    (cartridge-prefix "kont_perm_vocab")
                                    (gsc-bin #f)
                                    (cc-bin "cc")
                                    (keep-intermediates? #f))
  (unless (flat-vocab-validate-atlas atlas)
    (error "FlatVocabAtlas failed structural or 60-bit fixnum validation before PERM emission"))
  (let* ((t0      (%now-ms))
         (abs-o1  (path-normalize out-o1-path))
         (out-dir (path-directory abs-o1))
         (tag     (string-append cartridge-prefix "_" (number->string (getpid))))
         (p-vb    (path-expand (string-append tag "_vb.bin") out-dir))
         (p-vo    (path-expand (string-append tag "_vo.bin") out-dir))
         (p-pt    (path-expand (string-append tag "_pt.bin") out-dir))
         (p-bs    (path-expand (string-append tag "_bs.bin") out-dir))
         (p-co    (path-expand (string-append tag "_co.bin") out-dir))
         (p-ci    (path-expand (string-append tag "_ci.bin") out-dir))
         (p-asm   (path-expand (string-append tag "_blobs.S") out-dir))
         (p-obj   (path-expand (string-append tag "_blobs.o") out-dir))
         (p-scm   (path-expand (string-append tag "_stub.scm") out-dir))
         (vb      (flat-vocab-atlas-vocab-bytes atlas))
         (vo      (flat-vocab-atlas-vocab-offs atlas))
         (pt      (flat-vocab-atlas-phase-table atlas))
         (bs      (flat-vocab-atlas-bpe-hash-slots atlas))
         (co      (flat-vocab-atlas-first-byte-csr-offs atlas))
         (ci      (flat-vocab-atlas-first-byte-csr-ids atlas))
         (b-vb    (##u8vector-length vb))
         (b-vo    (fx* (##u32vector-length vo) 4))
         (b-pt    (##u8vector-length pt))
         (b-bs    (fx* (##u64vector-length bs) 8))
         (b-co    (fx* (##u32vector-length co) 4))
         (b-ci    (fx* (##u32vector-length ci) 4))
         (blob-tot (fx+ b-vb (fx+ b-vo (fx+ b-pt (fx+ b-bs (fx+ b-co b-ci)))))))
    (create-directory* out-dir)
    (%write-u8vec-file    p-vb vb)
    (%write-u32vec-le-file p-vo vo)
    (%write-u8vec-file    p-pt pt)
    (%write-u64vec-le-file p-bs bs)
    (%write-u32vec-le-file p-co co)
    (%write-u32vec-le-file p-ci ci)
    (%emit-cartridge-asm p-asm cartridge-prefix
      (list (list "vocab_bytes"    b-vb +gambit-subtype-u8vector+  p-vb)
            (list "vocab_offs"     b-vo +gambit-subtype-u32vector+ p-vo)
            (list "phase_table"    b-pt +gambit-subtype-u8vector+  p-pt)
            (list "bpe_hash_slots" b-bs +gambit-subtype-u64vector+ p-bs)
            (list "csr_offs"       b-co +gambit-subtype-u32vector+ p-co)
            (list "csr_ids"        b-ci +gambit-subtype-u32vector+ p-ci)))
    (%emit-cartridge-scm p-scm cartridge-prefix
                         (flat-vocab-atlas-vocab-size atlas)
                         (flat-vocab-atlas-max-tok-len atlas)
                         b-vb b-vo b-pt b-bs b-co b-ci)
    (let ((t1 (%now-ms)))
      (run-process [cc-bin "-c" p-asm "-o" p-obj] check-status: #t)
      (let ((t2 (%now-ms))
            (gsc (or gsc-bin (%default-gsc-bin))))
        (run-process [gsc "-ld-options" p-obj "-o" abs-o1 p-scm] check-status: #t)
        (let* ((t3 (%now-ms))
               (o1-sz (file-info-size (file-info abs-o1))))
          (unless keep-intermediates?
            (for-each %safe-delete-file
              (list p-vb p-vo p-pt p-bs p-co p-ci p-asm p-obj p-scm)))
          (make-perm-cartridge-build-report
            abs-o1
            o1-sz
            (flat-vocab-atlas-vocab-size atlas)
            (flat-vocab-atlas-max-tok-len atlas)
            blob-tot
            6
            (- t1 t0)
            (- t2 t1)
            (- t3 t2)
            (- t3 t0)))))))

(def (build-perm-vocab-cartridge-from-hf-json (hf-json-path : :string)
                                              (out-o1-path : :string)
                                              (padded-size 0)
                                              (max-len-cap 64)
                                              (cartridge-prefix "kont_perm_vocab"))
  (let* ((vocab-vec (load-hf-tokenizer-vocab-bytes hf-json-path padded-size))
         (atlas     (build-flat-vocab-atlas vocab-vec max-len-cap)))
    (build-perm-vocab-cartridge-o1 atlas out-o1-path cartridge-prefix)))

;; Zero-copy O(1) loader: maps read-only `___PERM` vectors directly into a
;; `FlatVocabAtlas` with 0 byte copy, 0 GC sweep cost, and O(1) header check
;; (pass `full-validate?: #t` to run an O(V + M) full payload scan).
(def (load-perm-vocab-cartridge-o1 (o1-path : :string) (full-validate? #f))
  (let ((abs-o1 (path-normalize o1-path)))
    (load abs-o1)
    (let ((tup (eval '*kontinuum-last-perm-vocab-tuple*)))
      (unless (and (vector? tup) (fx= (##vector-length tup) 8))
        (error "Invalid PERM vocab cartridge tuple after load" abs-o1))
      (let ((atlas (make-flat-vocab-atlas-from-arrays
                     (##vector-ref tup 0)
                     (##vector-ref tup 1)
                     (##vector-ref tup 2)
                     (##vector-ref tup 3)
                     (##vector-ref tup 4)
                     (##vector-ref tup 5)
                     (##vector-ref tup 6)
                     (##vector-ref tup 7))))
        (unless (if full-validate?
                  (flat-vocab-validate-atlas atlas)
                  (flat-vocab-validate-atlas-fast atlas))
          (error "Loaded PERM vocab cartridge failed invariant validation" abs-o1))
        atlas))))

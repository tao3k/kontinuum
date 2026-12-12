;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generalized Offline Flat Pointer-Free Gambit `___PERM` `.o1` Static Table
;;; Cartridge Builder & Zero-Copy Loader (`dev/tools/perm-table-cartridge.ss`).
;;;
;;; Completes Actor-Fanout Memory-Domain Matrix coverage (#2, #3, #4a alongside
;;; `vocab-perm-cartridge.ss` #1) while enforcing all Four Iron Laws:
;;;   1. Zero Pointer Graph (`reloff = 0` — zero `dyld` ASLR relocation avalanche):
;;;      every table is flattened into homogeneous numeric `u8vector`/`u32vector`/
;;;      `u64vector` blobs placed in `__TEXT,__const` / `.rodata`.
;;;   2. Bypass `gsc` Large-Literal AST Wall:
;;;      raw LE binary blobs + `.incbin` assembly + tiny `_Static_assert`-checked
;;;      Gambit `.scm` stub compiling multi-MB tables in `< 0.5 s`.
;;;   3. Strict 60-Bit Fixnum Ceiling:
;;;      validates EVERY `u64vector` element strictly `< 2^60` before emission
;;;      so `##u64vector-ref` NEVER allocates a Bignum (`0 B/op`, `0 GC`).
;;;   4. Memory-Domain Boundary Guardrail:
;;;      symbolic Engram cartridges enforce a hard `<= 16 MiB` static-image cap
;;;      (large neural Engram tables MUST stay in `___PERM` Bloom index + external
;;;      `16 KiB`-aligned `mmap`); Safetensors index cartridges keep only the
;;;      metadata/MPH offset index in `___PERM` while weights remain in `mmap`.

(import (only-in :std/misc/process run-process)
        (only-in :std/os/pid getpid)
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
                 unboxed-fixnum-word?
                 mask-sixty-bit))

(export
  +perm-tag+
  +perm-subtype-byte-vec+
  +perm-subtype-word-vec+
  +perm-subtype-quad-vec+
  +symbolic-engram-max-bytes+
  +metal-page-align-bytes+
  (struct-out perm-table-build-report)
  (struct-out perm-table-cartridge)
  perm-header-word
  perm-validate-quad-vector?
  build-perm-table-cartridge
  load-perm-table-cartridge
  build-perm-dfa-cartridge
  perm-dfa-step
  build-perm-safetensors-index-cartridge
  perm-safetensors-lookup
  build-perm-symbolic-engram-cartridge
  perm-symbolic-engram-lookup)

(def +perm-tag+                  6)
(def +perm-subtype-byte-vec+     21) ;; ___sU8VECTOR
(def +perm-subtype-word-vec+     25) ;; ___sU32VECTOR
(def +perm-subtype-quad-vec+     28) ;; ___sU64VECTOR
(def +symbolic-engram-max-bytes+ (* 16 1024 1024)) ;; 16 MiB hard cap (#4a vs #4b)
(def +metal-page-align-bytes+    16384)            ;; 16 KiB Apple Silicon Metal page

;; Zero ASCII digits in struct or slot names.
(defstruct perm-table-build-report
  ((cartridge-path      : :string)
   (cartridge-bytes     : :fixnum)
   (kind                : :symbol)
   (profile-digest      : :fixnum)
   (blob-total-bytes    : :fixnum)
   (pointer-free-arrays : :fixnum)
   (write-ms            : :flonum)
   (assemble-ms         : :flonum)
   (compile-ms          : :flonum)
   (total-ms            : :flonum))
  transparent: #t
  final: #t)

(defstruct perm-table-cartridge
  ((kind           : :symbol)
   (profile-digest : :fixnum)
   (meta-vec       : :vector)
   (tables         : :list))
  transparent: #t
  final: #t)

(def (perm-header-word (byte-len : :fixnum) (subtype : :fixnum))
  (+ (arithmetic-shift byte-len 8)
     (arithmetic-shift subtype 3)
     +perm-tag+))

(def (perm-validate-quad-vector? (v : :u64vector)) => :boolean
  (let ((n (##u64vector-length v)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        ((unboxed-fixnum-word? (##u64vector-ref v i)) (lp (fx+ i 1)))
        (else #f)))))

(def (%now-ms)
  (* 1000.0 (time->seconds (current-time))))

(def (%default-gsc-bin)
  (let ((gsc-in-home (path-expand "bin/gsc" (gerbil-home))))
    (if (file-exists? gsc-in-home) gsc-in-home "gsc")))

(def (%safe-delete-file path)
  (when (file-exists? path)
    (with-catch (lambda (_e) (void)) (lambda () (delete-file path)))))

(def (%write-byte-vec-file (path : :string) (v : :u8vector))
  (call-with-output-file path
    (lambda (port)
      (let ((n (##u8vector-length v)))
        (when (fx> n 0)
          (write-subu8vector v 0 n port))))))

(def (%write-word-vec-le-file (path : :string) (v : :u32vector))
  (let* ((n   (##u32vector-length v))
         (buf (make-u8vector (fx* n 4) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((val (##u32vector-ref v i))
            (off (fx* i 4)))
        (##u8vector-set! buf off         (fxand val #xFF))
        (##u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right val 8) #xFF))
        (##u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right val 16) #xFF))
        (##u8vector-set! buf (fx+ off 3) (fxand (fxarithmetic-shift-right val 24) #xFF))))
    (%write-byte-vec-file path buf)))

(def (%write-quad-vec-le-file (path : :string) (v : :u64vector))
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
    (%write-byte-vec-file path buf)))

(def (%classify-array arr)
  (cond
    ((u8vector? arr)
     (values +perm-subtype-byte-vec+ "___sU8VECTOR" (##u8vector-length arr) %write-byte-vec-file))
    ((u32vector? arr)
     (values +perm-subtype-word-vec+ "___sU32VECTOR" (fx* (##u32vector-length arr) 4) %write-word-vec-le-file))
    ((u64vector? arr)
     (unless (perm-validate-quad-vector? arr)
       (error "PERM cartridge u64vector violates 60-bit unboxed fixnum ceiling"))
     (values +perm-subtype-quad-vec+ "___sU64VECTOR" (fx* (##u64vector-length arr) 8) %write-quad-vec-le-file))
    (else
     (error "PERM cartridge requires pointer-free u8vector, u32vector, or u64vector" arr))))

(def (%emit-asm-blob port (sym : :string) (byte-len : :fixnum) (subtype : :fixnum) (bin-path : :string))
  (let ((hd (perm-header-word byte-len subtype)))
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

;; Generic multi-array pointer-free Gambit `___PERM` `.o1` cartridge builder.
;; `named-arrays` is an alist `((name-string . numeric-u8/u32/u64vector) ...)`.
(def (build-perm-table-cartridge (kind : :symbol)
                                 (profile-digest : :fixnum)
                                 (meta-list : :list)
                                 (named-arrays : :list)
                                 (out-path : :string)
                                 (cartridge-prefix "kont_perm_table")
                                 (gsc-bin #f)
                                 (cc-bin "cc")
                                 (keep-intermediates? #f))
  (when (null? named-arrays)
    (error "PERM cartridge requires at least one numeric array"))
  (let* ((t0      (%now-ms))
         (abs-out (path-normalize out-path))
         (out-dir (path-directory abs-out))
         (tag     (string-append cartridge-prefix "_" (number->string (getpid))))
         (p-asm   (path-expand (string-append tag "_blobs.S") out-dir))
         (p-obj   (path-expand (string-append tag "_blobs.o") out-dir))
         (p-scm   (path-expand (string-append tag "_stub.scm") out-dir))
         (p-dig   (mask-sixty-bit profile-digest)))
    (create-directory* out-dir)
    (let* ((specs
            (let lp ((rest named-arrays) (idx 0) (acc '()))
              (if (null? rest)
                (reverse acc)
                (let* ((entry (car rest))
                       (name  (car entry))
                       (arr   (cdr entry))
                       (sym   (string-append cartridge-prefix "_arr_" (number->string idx)))
                       (p-bin (path-expand (string-append tag "_arr_" (number->string idx) ".bin") out-dir)))
                  (let-values (((subtype c-sub byte-len writer) (%classify-array arr)))
                    (writer p-bin arr)
                    (lp (cdr rest) (fx+ idx 1)
                        (cons (list name sym subtype c-sub byte-len p-bin) acc)))))))
           (blob-tot (apply + (map (lambda (s) (list-ref s 4)) specs))))
      ;; Emit `.incbin` assembly placing every vector in `__TEXT,__const` / `.rodata`.
      (call-with-output-file p-asm
        (lambda (port)
          (display "/* Auto-generated pointer-free Gambit ___PERM table blobs */\n" port)
          (display "#ifdef __APPLE__\n" port)
          (display ".section __TEXT,__const\n" port)
          (display "#else\n" port)
          (display ".section .rodata\n" port)
          (display "#endif\n" port)
          (for-each
            (lambda (s)
              (%emit-asm-blob port (list-ref s 1) (list-ref s 4) (list-ref s 2) (list-ref s 5)))
            specs)
          (display ".balign 16\n" port)))
      ;; Emit tiny `_Static_assert`-checked Gambit `.scm` stub.
      (call-with-output-file p-scm
        (lambda (port)
          (display "(c-declare #<<END-C\n" port)
          (display "#include <stddef.h>\n" port)
          (for-each
            (lambda (s)
              (let ((sym      (list-ref s 1))
                    (subtype  (list-ref s 2))
                    (c-sub    (list-ref s 3))
                    (byte-len (list-ref s 4)))
                (display (string-append
                           "_Static_assert(___MAKE_HD(" (number->string byte-len)
                           "UL, " c-sub ", ___PERM) == "
                           (number->string (perm-header-word byte-len subtype))
                           "UL, \"" sym " PERM header mismatch\");\n")
                         port)
                (display (string-append "extern const ___WORD " sym "[];\n") port)))
            specs)
          (display "END-C\n)\n" port)
          (display "(define *kontinuum-last-perm-table-tuple* (vector '" port)
          (display (symbol->string kind) port)
          (display " " port)
          (display (number->string p-dig) port)
          (display " (vector" port)
          (for-each (lambda (m) (display " " port) (display (number->string m) port)) meta-list)
          (display ") (list" port)
          (for-each
            (lambda (s)
              (let ((name (list-ref s 0))
                    (sym  (list-ref s 1)))
                (display (string-append
                           " (cons '" name
                           " ((c-lambda () scheme-object \"___return(___SUBTYPED_FROM_START((___WORD*)"
                           sym "));\")))")
                         port)))
            specs)
          (display ")))\n" port)))
      (let ((t1 (%now-ms)))
        (run-process [cc-bin "-c" p-asm "-o" p-obj] check-status: #t)
        (let ((t2 (%now-ms))
              (gsc (or gsc-bin (%default-gsc-bin))))
          (run-process [gsc "-ld-options" p-obj "-o" abs-out p-scm] check-status: #t)
          (let* ((t3 (%now-ms))
                 (out-sz (file-info-size (file-info abs-out))))
            (unless keep-intermediates?
              (for-each %safe-delete-file
                (append (map (lambda (s) (list-ref s 5)) specs)
                        (list p-asm p-obj p-scm))))
            (make-perm-table-build-report
              abs-out out-sz kind p-dig blob-tot (length specs)
              (- t1 t0) (- t2 t1) (- t3 t2) (- t3 t0))))))))

(def (load-perm-table-cartridge (cartridge-path : :string))
  (load (path-normalize cartridge-path))
  (let ((tup (##global-var-ref (##make-global-var '*kontinuum-last-perm-table-tuple*))))
    (unless (and (vector? tup) (fx= (vector-length tup) 4))
      (error "Loaded PERM table cartridge did not publish expected 4-tuple" cartridge-path))
    (make-perm-table-cartridge
      (vector-ref tup 0)
      (vector-ref tup 1)
      (vector-ref tup 2)
      (vector-ref tup 3))))

;; ============================================================================
;; Domain Cartridge #2: Contract-Decoder Grammar DFA (`___PERM`)
;; ============================================================================

;; Flat CSR DFA:
;;   `state-offsets` (u32vector, len = num-states + 1)
;;   `edge-symbols`  (u32vector, sorted symbol IDs per state)
;;   `edge-targets`  (u32vector, destination state IDs)
;;   `accept-bitset` (u64vector, 60 bits per word — unboxed fixnum!)
(def (build-perm-dfa-cartridge (profile-digest : :fixnum)
                               (num-states : :fixnum)
                               (state-offsets : :u32vector)
                               (edge-symbols : :u32vector)
                               (edge-targets : :u32vector)
                               (accept-bitset : :u64vector)
                               (out-path : :string)
                               (gsc-bin #f))
  (unless (fx= (##u32vector-length state-offsets) (fx+ num-states 1))
    (error "DFA state-offsets length must equal num-states + 1"))
  (unless (fx= (##u32vector-length edge-symbols) (##u32vector-length edge-targets))
    (error "DFA edge-symbols and edge-targets lengths must match"))
  (build-perm-table-cartridge
    'contract-dfa
    profile-digest
    (list num-states (##u32vector-length edge-symbols))
    (list (cons "state-offsets" state-offsets)
          (cons "edge-symbols"  edge-symbols)
          (cons "edge-targets"  edge-targets)
          (cons "accept-bitset" accept-bitset))
    out-path
    "kont_perm_dfa"
    gsc-bin))

;; Zero-allocation binary search DFA step over `___PERM` CSR arrays.
;; Returns next state fixnum, or `-1` on rejected transition.
(def (perm-dfa-step (cart : perm-table-cartridge)
                    (state : :fixnum)
                    (sym-id : :fixnum)) => :fixnum
  (let* ((tbls (perm-table-cartridge-tables cart))
         (offs (cdr (assq 'state-offsets tbls)))
         (syms (cdr (assq 'edge-symbols tbls)))
         (tgts (cdr (assq 'edge-targets tbls)))
         (lo0  (##u32vector-ref offs state))
         (hi0  (fx- (##u32vector-ref offs (fx+ state 1)) 1)))
    (let lp ((lo lo0) (hi hi0))
      (if (fx> lo hi)
        -1
        (let* ((mid (fxarithmetic-shift-right (fx+ lo hi) 1))
               (k   (##u32vector-ref syms mid)))
          (cond
            ((fx= k sym-id) (##u32vector-ref tgts mid))
            ((fx< k sym-id) (lp (fx+ mid 1) hi))
            (else           (lp lo (fx- mid 1)))))))))

;; ============================================================================
;; Domain Cartridge #3: Safetensors MPH / Open-Addressed Weight Index (`___PERM`)
;; ============================================================================

;; "Index in ___PERM, weights in external 16 KiB mmap".
;; `key-hashes`, `byte-offsets`, `byte-lengths` are power-of-two open-addressed
;; `u64vector` arrays (`0` in `key-hashes` = empty slot; all entries `< 2^60`).
(def (build-perm-safetensors-index-cartridge (profile-digest : :fixnum)
                                             (key-hashes : :u64vector)
                                             (byte-offsets : :u64vector)
                                             (byte-lengths : :u64vector)
                                             (dtype-ndims : :u32vector)
                                             (out-path : :string)
                                             (require-page-aligned? #t)
                                             (gsc-bin #f))
  (let ((cap (##u64vector-length key-hashes)))
    (unless (and (fx>= cap 4) (fx= (fxand cap (fx- cap 1)) 0))
      (error "Safetensors index capacity must be a power of two >= 4"))
    (unless (and (fx= (##u64vector-length byte-offsets) cap)
                 (fx= (##u64vector-length byte-lengths) cap)
                 (fx= (##u32vector-length dtype-ndims) cap))
      (error "Safetensors index parallel arrays must share exact capacity"))
    (when require-page-aligned?
      (let lp ((i 0))
        (when (fx< i cap)
          (when (fx> (##u64vector-ref key-hashes i) 0)
            (let ((off (##u64vector-ref byte-offsets i)))
              (unless (fx= (fxand off (fx- +metal-page-align-bytes+ 1)) 0)
                (error "Safetensors weight offset violates 16 KiB Metal page alignment" i off))))
          (lp (fx+ i 1)))))
    (build-perm-table-cartridge
      'safetensors-mph
      profile-digest
      (list cap (if require-page-aligned? 1 0))
      (list (cons "key-hashes"   key-hashes)
            (cons "byte-offsets" byte-offsets)
            (cons "byte-lengths" byte-lengths)
            (cons "dtype-ndims"  dtype-ndims))
      out-path
      "kont_perm_stidx"
      gsc-bin)))

;; Zero-allocation open-addressed lookup in `___PERM` Safetensors index.
;; Returns `(values byte-offset byte-length dtype-ndim)` or `(values -1 0 0)` on miss.
(def (perm-safetensors-lookup (cart : perm-table-cartridge)
                              (key-hash : :fixnum))
  (let* ((tbls (perm-table-cartridge-tables cart))
         (kh   (cdr (assq 'key-hashes tbls)))
         (offs (cdr (assq 'byte-offsets tbls)))
         (lens (cdr (assq 'byte-lengths tbls)))
         (dt   (cdr (assq 'dtype-ndims tbls)))
         (cap  (##u64vector-length kh))
         (mask (fx- cap 1))
         (k    (mask-sixty-bit key-hash)))
    (if (fx= k 0)
      (values -1 0 0)
      (let lp ((probe 0) (idx (fxand k mask)))
        (if (fx>= probe cap)
          (values -1 0 0)
          (let ((cur (##u64vector-ref kh idx)))
            (cond
              ((fx= cur k)
               (values (##u64vector-ref offs idx)
                       (##u64vector-ref lens idx)
                       (##u32vector-ref dt idx)))
              ((fx= cur 0)
               (values -1 0 0))
              (else
               (lp (fx+ probe 1) (fxand (fx+ idx 1) mask))))))))))

;; ============================================================================
;; Domain Cartridge #4a: Lightweight Symbolic Engram Draft Table (`<= 16 MiB`)
;; ============================================================================

;; Enforces Memory-Domain Matrix #4a vs #4b guardrail: strictly `<= 16 MiB`!
(def (build-perm-symbolic-engram-cartridge (profile-digest : :fixnum)
                                           (ngram-keys : :u64vector)
                                           (draft-tokens : :u32vector)
                                           (draft-scores : :u32vector)
                                           (out-path : :string)
                                           (gsc-bin #f))
  (let* ((cap (##u64vector-length ngram-keys))
         (tot (fx+ (fx* cap 8) (fx* cap 4) (fx* cap 4))))
    (unless (and (fx>= cap 4) (fx= (fxand cap (fx- cap 1)) 0))
      (error "Symbolic Engram table capacity must be a power of two >= 4"))
    (unless (and (fx= (##u32vector-length draft-tokens) cap)
                 (fx= (##u32vector-length draft-scores) cap))
      (error "Symbolic Engram parallel arrays must share exact capacity"))
    (when (fx> tot +symbolic-engram-max-bytes+)
      (error "Symbolic Engram cartridge exceeds 16 MiB static-image guardrail; use ___PERM Bloom + 16 KiB mmap instead"
             tot +symbolic-engram-max-bytes+))
    (build-perm-table-cartridge
      'symbolic-engram
      profile-digest
      (list cap tot)
      (list (cons "ngram-keys"   ngram-keys)
            (cons "draft-tokens" draft-tokens)
            (cons "draft-scores" draft-scores))
      out-path
      "kont_perm_engram"
      gsc-bin)))

;; Zero-allocation open-addressed lookup in `___PERM` Symbolic Engram draft table.
;; Returns `(values draft-token draft-score)` or `(values -1 0)` on miss.
(def (perm-symbolic-engram-lookup (cart : perm-table-cartridge)
                                  (ngram-key : :fixnum))
  (let* ((tbls (perm-table-cartridge-tables cart))
         (keys (cdr (assq 'ngram-keys tbls)))
         (toks (cdr (assq 'draft-tokens tbls)))
         (scrs (cdr (assq 'draft-scores tbls)))
         (cap  (##u64vector-length keys))
         (mask (fx- cap 1))
         (k    (mask-sixty-bit ngram-key)))
    (if (fx= k 0)
      (values -1 0)
      (let lp ((probe 0) (idx (fxand k mask)))
        (if (fx>= probe cap)
          (values -1 0)
          (let ((cur (##u64vector-ref keys idx)))
            (cond
              ((fx= cur k)
               (values (##u32vector-ref toks idx)
                       (##u32vector-ref scrs idx)))
              ((fx= cur 0)
               (values -1 0))
              (else
               (lp (fx+ probe 1) (fxand (fx+ idx 1) mask))))))))))

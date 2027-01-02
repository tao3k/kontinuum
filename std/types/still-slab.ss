;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Types` Memory Layout Domain: Immortal `still` Slab
;;; Interface, Native `:std/iter` Protocol, SRFI-230 Seqlock Brackets &
;;; Compile-Time `define-still-slab-schema` Macro Compiler
;;; (`std/types/still-slab.ss`).
;;;
;;; Formal Feature Names:
;;;   - 'compile-time-still-slab-schema-compiler
;;;   - 'srfi-atomic-seqlock-hygienic-macros
;;; Formal Implementation Names:
;;;   - 'syntax-case-cacheline-aligned-unboxed-u64-slab-compiler
;;;   - 'modulo-sixty-bit-acquire-release-seqlock-bracket
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward imports.
;;;   - Compile-time geometry enforcement:
;;;       1. Sequential non-overlapping word offsets `0 .. F-1`.
;;;       2. Cell stride rounded to exact multiple of `(cacheline-bytes / 8)`
;;;          words (default `16` words = `128 B`, zero false sharing).
;;;       3. Gambit object-header compensation (`pad-words`) aligning cell 0
;;;          to `128 B`: `(hdr + pad * 8) mod 128 == 0`.
;;;       4. Every field bit-width enforced in `[1, 60]` at macro-expansion time
;;;          so every hot read/write remains an unboxed Gambit fixnum (`0 GC`).
;;;   - Automatic `:std/interface` (`StillSlabIface`) and `:std/iter`
;;;     (`Iterable`) vtable implementations on every generated slab struct.

(import :std/interface
        :std/iter
        :std/sync/atomic
        (only-in :clan/poo/object .def .o))

(export
  ;; Native `:std/interface` vtable contract for immortal `still` slabs
  StillSlabIface
  StillSlabIface?
  is-StillSlabIface?
  StillSlabIface-slab-vector
  StillSlabIface-slot-count
  StillSlabIface-stride-words
  StillSlabIface-pad-words
  StillSlabIface-byte-footprint
  StillSlabIface-seqlock-version

  ;; Native `:std/iter` Iterator over any `StillSlabIface`
  (struct-out still-slab-slot-iterator)
  in-still-slab-slots

  ;; Formal Slab Geometry & Modulo-2^60 Seqlock Arithmetic
  +still-slab-fixnum-limit+
  +still-slab-fixnum-mask+
  +still-slab-cacheline-bytes+
  +still-slab-default-retry-cap+
  slab-pad-words-for-cacheline
  slab-stride-words-for-fields
  slab-unboxed-mask
  slab-seqlock-next-even
  slab-cell-aligned-byte-addr

  ;; Hygienic Zero-Closure SRFI-230 Seqlock Brackets & Schema Compiler
  still-slab-set-yield-hook!
  still-slab-yield!
  with-seqlock-read
  with-seqlock-write!
  with-seqlock-write-nothrow!
  define-still-slab-schema)

;; ============================================================================
;; 1. Native Gerbil `:std/interface` Vtable & `:std/iter` Slab Iterator
;; ============================================================================

(interface StillSlabIface
  (slab-vector)
  (slot-count) => :fixnum
  (stride-words) => :fixnum
  (pad-words) => :fixnum
  (byte-footprint) => :fixnum
  (seqlock-version) => :fixnum)

;; Yields aligned word base offset `(pad + idx * stride)` for `0 <= idx < cap`.
(defstruct still-slab-slot-iterator
  ((cur-base :- :fixnum)
   (end-base :- :fixnum)
   (stride   :- :fixnum))
  final: #t)

(def (%still-slab-iter-next! (it : still-slab-slot-iterator))
  (let ((b (still-slab-slot-iterator-cur-base it)))
    (if (fx>= b (still-slab-slot-iterator-end-base it))
      #!eof
      (begin
        (set! (still-slab-slot-iterator-cur-base it)
              (fx+ b (still-slab-slot-iterator-stride it)))
        b))))

(implement Iterator still-slab-slot-iterator
  (next! %still-slab-iter-next!))

(def (in-still-slab-slots slab)
  (let* ((iface  (cast StillSlabIface slab))
         (pad    (StillSlabIface-pad-words iface))
         (cnt    (StillSlabIface-slot-count iface))
         (stride (StillSlabIface-stride-words iface)))
    (cast Iterator (make-still-slab-slot-iterator pad (fx+ pad (fx* cnt stride)) stride))))

;; ============================================================================
;; 2. Formal Unboxed `still`-Slab Geometry & Seqlock Arithmetic
;; ============================================================================

(def +still-slab-fixnum-limit+ 1152921504606846976) ;; 2^60
(def +still-slab-fixnum-mask+  1152921504606846975) ;; 2^60 - 1
(def +still-slab-cacheline-bytes+ 128)
(def +still-slab-default-retry-cap+ 64)

;; Leading pad words compensating for 8B/16B Gambit object header so
;; `(hdr-bytes + pad * 8) mod cacheline-bytes == 0`.
(def (slab-pad-words-for-cacheline (hdr-bytes : :fixnum)
                                   (cacheline-bytes : :fixnum := 128)) => :fixnum
  (let ((rem (fxmodulo hdr-bytes cacheline-bytes)))
    (if (fx= rem 0)
      0
      (fxquotient (fx- cacheline-bytes rem) 8))))

;; Minimum word stride >= `n-fields` that is an exact positive multiple of
;; `(cacheline-bytes / 8)` words (zero false sharing across adjacent cells).
(def (slab-stride-words-for-fields (n-fields : :fixnum)
                                   (cacheline-bytes : :fixnum := 128)) => :fixnum
  (let* ((cl-words (fxquotient cacheline-bytes 8))
         (need     (fxmax 1 n-fields))
         (lines    (fxquotient (fx+ need (fx- cl-words 1)) cl-words)))
    (fx* lines cl-words)))

;; Exact bitmask `(2^bits - 1)` guaranteed `< 2^60` for `1 <= bits <= 60`.
(def (slab-unboxed-mask (bits : :fixnum)) => :fixnum
  (if (or (fx<= bits 0) (fx> bits 60))
    (error "slab-unboxed-mask requires 1 <= bits <= 60" bits)
    (fx- (fxarithmetic-shift-left 1 bits) 1)))

;; Modulo-2^60 seqlock advance preserving unboxed Gambit fixnum parity.
(def (slab-seqlock-next-even (v : :fixnum)) => :fixnum
  (fxand (fxwrap+ v 2) +still-slab-fixnum-mask+))

(def (slab-cell-aligned-byte-addr (hdr-bytes : :fixnum)
                                  (pad-words : :fixnum)
                                  (slot-idx : :fixnum)
                                  (stride-words : :fixnum)) => :fixnum
  (fx+ hdr-bytes (fx* (fx+ pad-words (fx* slot-idx stride-words)) 8)))

;; ============================================================================
;; 3. Hygienic Zero-Closure SRFI-230 Seqlock Read & Write Brackets
;; ============================================================================

(defsyntax (with-seqlock-read stx)
  (syntax-case stx ()
    ((_ (seq-box retry-cap on-fail-expr) body ...)
     #'(let ((%sb seq-box)
             (%cap retry-cap))
         (let %seq-lp ((%tries 0))
           (if (##fx>= %tries %cap)
             on-fail-expr
             (let ((%v0 (atomic-fxbox-ref %sb (memory-order acquire))))
               (if (##fx= (##fxand %v0 1) 1)
                 (%seq-lp (##fx+ %tries 1))
                 (let ((%res (let () body ...)))
                   (atomic-fence (memory-order acquire))
                   (let ((%v1 (atomic-fxbox-ref %sb (memory-order acquire))))
                     (if (##fx= %v0 %v1)
                       %res
                       (%seq-lp (##fx+ %tries 1)))))))))))))

;; Tier-0 zero-allocation atomic yield hook docked downward by Tier-1
;; `std/contracts/host-thread-port-capability` (preserving strict DAG rank
;; `std/types < std/contracts` with `GLOBAL_SCC = 0` and zero raw thread calls).
(def *%still-slab-yield-hook* (make-atomic-box #f))

(def (still-slab-set-yield-hook! fn) => :void
  (atomic-box-set! *%still-slab-yield-hook* fn (memory-order release))
  (void))

(def (still-slab-yield!) => :void
  (let ((fn (atomic-box-ref *%still-slab-yield-hook* (memory-order acquire))))
    (when fn (fn))
    (void)))

;; Lock-free multi-writer-safe (MWMR) even-to-odd CAS seqlock write bracket with
;; exception-safe `unwind-protect` release for arbitrary bodies that may raise.
;; For pure non-throwing unboxed primitive slab writes, use `with-seqlock-write-nothrow!`
;; to achieve strictly 0 B/op (zero closures, zero `dynamic-wind` wind-frame).
(defsyntax (with-seqlock-write! stx)
  (syntax-case stx ()
    ((_ (seq-box) body ...)
     #'(let ((%sb seq-box))
         (let %acq-lp ()
           (let ((%v0 (atomic-fxbox-ref %sb (memory-order acquire))))
             (if (##fx= (##fxand %v0 1) 1)
               (begin
                 (still-slab-yield!)
                 (%acq-lp))
               (let ((%v-odd  (##fxand (##fx+ %v0 1) +still-slab-fixnum-mask+))
                     (%v-even (##fxand (##fx+ %v0 2) +still-slab-fixnum-mask+)))
                 (if (##fx= (atomic-fxbox-compare-and-swap!
                              %sb %v0 %v-odd (memory-order acquire-release))
                            %v0)
                   (unwind-protect
                     (begin body ...)
                     (atomic-fxbox-set! %sb %v-even (memory-order release)))
                   (%acq-lp))))))))))

;; Strictly zero-allocation (`0 B/op`, zero closures, zero `dynamic-wind`) MWMR
;; even-to-odd CAS seqlock write bracket for non-throwing unboxed primitive
;; `still`-slab updates (`##fx+`, `##u64vector-set!`, etc.).
(defsyntax (with-seqlock-write-nothrow! stx)
  (syntax-case stx ()
    ((_ (seq-box) body ...)
     #'(let ((%sb seq-box))
         (let %acq-lp ()
           (let ((%v0 (atomic-fxbox-ref %sb (memory-order acquire))))
             (if (##fx= (##fxand %v0 1) 1)
               (begin
                 (still-slab-yield!)
                 (%acq-lp))
               (let ((%v-odd  (##fxand (##fx+ %v0 1) +still-slab-fixnum-mask+))
                     (%v-even (##fxand (##fx+ %v0 2) +still-slab-fixnum-mask+)))
                 (if (##fx= (atomic-fxbox-compare-and-swap!
                              %sb %v0 %v-odd (memory-order acquire-release))
                            %v0)
                   (let ((%res (begin body ...)))
                     (atomic-fxbox-set! %sb %v-even (memory-order release))
                     %res)
                   (%acq-lp))))))))))

;; ============================================================================
;; 4. Compile-Time `define-still-slab-schema` Macro Compiler (`syntax-case`)
;; ============================================================================

(begin-syntax
  (def (%slab-make-id ctx . parts)
    (datum->syntax
      ctx
      (string->symbol
        (apply string-append
               (map (lambda (p)
                      (cond ((string? p) p)
                            ((symbol? p) (symbol->string p))
                            ((identifier? p) (symbol->string (stx-e p)))
                            (else (error "%slab-make-id: invalid part" p))))
                    parts)))))

  (def (%slab-kebab->pascal str)
    (let loop ((i 0) (cap? #t) (acc '()))
      (if (fx>= i (string-length str))
        (list->string (reverse acc))
        (let ((ch (string-ref str i)))
          (if (char=? ch #\-)
            (loop (fx+ i 1) #t acc)
            (loop (fx+ i 1) #f
                  (cons (if cap? (char-upcase ch) ch) acc)))))))

  (def (%parse-slab-fields stx fields-stx)
    (let ((entries (syntax->list fields-stx)))
      (when (null? entries)
        (raise-syntax-error 'define-still-slab-schema "fields list must be non-empty" stx))
      (let lp ((rest entries) (off 0) (seen '()) (out '()))
        (if (null? rest)
          (reverse out)
          (syntax-case (car rest) ()
            ((fname bits-stx)
             (let ((fsym (stx-e #'fname))
                   (bits (stx-e #'bits-stx)))
               (unless (symbol? fsym)
                 (raise-syntax-error 'define-still-slab-schema "field name must be identifier" stx #'fname))
               (when (memq fsym seen)
                 (raise-syntax-error 'define-still-slab-schema "duplicate field name" stx #'fname))
               (unless (and (fixnum? bits) (fx>= bits 1) (fx<= bits 60))
                 (raise-syntax-error 'define-still-slab-schema
                                     "field bit-width must be integer in [1, 60] for unboxed Gambit fixnum"
                                     stx #'bits-stx))
               (let ((mask (- (expt 2 bits) 1)))
                 (lp (cdr rest) (fx+ off 1) (cons fsym seen)
                     (cons (list #'fname fsym off bits mask) out)))))
            (_ (raise-syntax-error 'define-still-slab-schema
                                   "expected (field-name bit-width) entry" stx (car rest)))))))))

(defsyntax (define-still-slab-schema stx)
  (syntax-case stx ()
    ((_ name-id clause ...)
     (identifier? #'name-id)
     (let lp ((rest (syntax->list #'(clause ...)))
              (feat #f) (impl #f) (cl-bytes 128) (fields-stx #f))
       (if (null? rest)
         (begin
           (unless feat (raise-syntax-error 'define-still-slab-schema "missing (feature: ...)" stx))
           (unless impl (raise-syntax-error 'define-still-slab-schema "missing (implementation: ...)" stx))
           (unless fields-stx (raise-syntax-error 'define-still-slab-schema "missing (fields: ...)" stx))
           (unless (and (fixnum? cl-bytes) (fx> cl-bytes 0) (fx= (fxmodulo cl-bytes 8) 0))
             (raise-syntax-error 'define-still-slab-schema "cacheline-bytes must be positive multiple of 8" stx))
           (let* ((parsed     (%parse-slab-fields stx fields-stx))
                  (n-fields   (length parsed))
                  (cl-words   (fxquotient cl-bytes 8))
                  (stride-w   (fx* (fxquotient (fx+ n-fields (fx- cl-words 1)) cl-words) cl-words))
                  (hdr-bytes  8)
                  (pad-w      (let ((r (fxmodulo hdr-bytes cl-bytes)))
                                (if (fx= r 0) 0 (fxquotient (fx- cl-bytes r) 8))))
                  (name-str   (symbol->string (stx-e #'name-id)))
                  (struct-id  (%slab-make-id #'name-id name-str "-slab"))
                  (ctor-id    (%slab-make-id #'name-id "make-" name-str "-slab"))
                  (vec-acc    (%slab-make-id #'name-id name-str "-slab-vec"))
                  (cap-acc    (%slab-make-id #'name-id name-str "-slab-capacity"))
                  (stride-acc (%slab-make-id #'name-id name-str "-slab-stride"))
                  (pad-acc    (%slab-make-id #'name-id name-str "-slab-pad"))
                  (seq-acc    (%slab-make-id #'name-id name-str "-slab-seqlock"))
                  (base-mac   (%slab-make-id #'name-id name-str "-slot-base"))
                  (bytes-fn   (%slab-make-id #'name-id name-str "-slab-byte-footprint"))
                  (seqver-fn  (%slab-make-id #'name-id name-str "-slab-seqlock-version"))
                  (iter-fn    (%slab-make-id #'name-id name-str "-slab-iter"))
                  (schema-id  (%slab-make-id #'name-id (%slab-kebab->pascal name-str) "Schema."))
                  (field-defs
                    (apply append
                      (map (lambda (f)
                             (let* ((f-sym  (cadr f))
                                    (f-off  (caddr f))
                                    (f-mask (car (cddddr f)))
                                    (ref-id (%slab-make-id #'name-id name-str "-" f-sym "-ref"))
                                    (set-id (%slab-make-id #'name-id name-str "-" f-sym "-set!")))
                               (list
                                 (with-syntax ((r-id ref-id) (off-d f-off))
                                   #'(defrules r-id ()
                                       ((_ vec base)
                                        (##u64vector-ref vec (##fx+ base off-d)))))
                                 (with-syntax ((s-id set-id) (off-d f-off) (msk-d f-mask))
                                   #'(defrules s-id ()
                                       ((_ vec base val)
                                        (##u64vector-set! vec (##fx+ base off-d) (##fxand val msk-d))))))))
                           parsed)))
                  (offs-alist  (map (lambda (f) (cons (cadr f) (caddr f))) parsed))
                  (masks-alist (map (lambda (f) (cons (cadr f) (car (cddddr f)))) parsed)))
             (with-syntax ((struct-id  struct-id)
                           (ctor-id    ctor-id)
                           (vec-acc    vec-acc)
                           (cap-acc    cap-acc)
                           (stride-acc stride-acc)
                           (pad-acc    pad-acc)
                           (seq-acc    seq-acc)
                           (base-mac   base-mac)
                           (bytes-fn   bytes-fn)
                           (seqver-fn  seqver-fn)
                           (iter-fn    iter-fn)
                           (schema-id  schema-id)
                           (feat-e     feat)
                           (impl-e     impl)
                           (cl-d       cl-bytes)
                           (stride-d   stride-w)
                           (pad-d      pad-w)
                           (nf-d       n-fields)
                           (offs-d     offs-alist)
                           (masks-d    masks-alist)
                           ((fdef ...) field-defs))
               #'(begin
                   (defstruct struct-id
                     ((vec      :- :u64vector)
                      (capacity :- :fixnum)
                      (stride   :- :fixnum)
                      (pad      :- :fixnum)
                      seqlock)
                     final: #t
                     constructor: :init!)
                   (defmethod {:init! struct-id}
                     (lambda (self (cap : :fixnum))
                       (when (fx<= cap 0)
                         (error "still-slab capacity must be positive" cap))
                       (let* ((total-words (fx+ pad-d (fx* cap stride-d)))
                              (raw         (make-u64vector total-words 0))
                              (immortal    (##still-copy raw)))
                         (struct-instance-init! self immortal cap stride-d pad-d (make-atomic-fxbox 0)))))
                   (def (bytes-fn (s : struct-id)) => :fixnum
                     (fx* (u64vector-length (vec-acc s)) 8))
                   (def (seqver-fn (s : struct-id)) => :fixnum
                     (atomic-fxbox-ref (seq-acc s) (memory-order acquire)))
                   (def (iter-fn (s : struct-id))
                     (in-still-slab-slots s))
                   (implement StillSlabIface struct-id
                     (slab-vector     vec-acc)
                     (slot-count      cap-acc)
                     (stride-words    stride-acc)
                     (pad-words       pad-acc)
                     (byte-footprint  bytes-fn)
                     (seqlock-version seqver-fn))
                   (implement Iterable struct-id
                     (iter iter-fn))
                   (defrules base-mac ()
                     ((_ pad idx)
                      (##fx+ pad (##fx* idx stride-d))))
                   fdef ...
                   (.def (schema-id self [])
                     feature-name:         feat-e
                     implementation-name:  impl-e
                     zero-ulp-exact?:      #t
                     mop-protocol-version: 1
                     cacheline-bytes:      cl-d
                     stride-words:         stride-d
                     pad-words:            pad-d
                     field-count:          nf-d
                     field-offsets:        (quote offs-d)
                     field-masks:          (quote masks-d)
                     create:               (lambda (cap) (ctor-id cap)))))))
         (syntax-case (car rest) ()
           ((feature: f)         (lp (cdr rest) #'f impl cl-bytes fields-stx))
           ((implementation: i)  (lp (cdr rest) feat #'i cl-bytes fields-stx))
           ((cacheline-bytes: c) (lp (cdr rest) feat impl (stx-e #'c) fields-stx))
           ((fields: f ...)      (lp (cdr rest) feat impl cl-bytes #'(f ...)))
           (_ (raise-syntax-error 'define-still-slab-schema "invalid schema clause" stx (car rest)))))))))

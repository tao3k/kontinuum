;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Dynamic UTF-8 Byte-Phase Automaton,
;;; Dual-Hypothesis Maximal-Munch BPE Coalescer & Pointer-Free Flat Vocab Atlas
;;; (`std/algorithms/utf-bpe-normalizer.ss`).
;;;
;;; Formal Feature Name:        `utf-bpe-normalizer`
;;; Formal Implementation Name: `byte-phase-automaton-and-flat-bpe-atlas`
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO runtime imports, 100% hardware-agnostic.
;;;   - Reuses Gerbil stdlib `:std/encoding/utf8` and `:std/encoding/json/util`.
;;;   - Provides a flat pointer-free 6-array `FlatVocabAtlas` (`u8vector`/`u32vector`/
;;;     `u64vector` with strictly 60-bit fixnum open-addressed hash slots) directly
;;;     bindable to Gambit `___PERM` static `.o1` cartridges with zero copy, zero GC
;;;     sweep overhead, and zero Bignum allocation on lookup (`0 B/op`).

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :std/encoding/utf8
                 utf8-encode utf8-decode utf8-decoded-length
                 utf8-error? UTF8Error-offset)
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file))

(export
  ;; Phase bit constants & accessors
  +utf8-phase-invalid-bit+
  +utf8-phase-all-cont-bit+
  pack-utf8-phase
  utf8-phase-invalid?
  utf8-phase-all-cont?
  utf8-phase-lead-need
  utf8-phase-trail-debt
  ;; Classification & O(1) automaton (backed by `:std/encoding/utf8`)
  classify-utf8-bytes
  build-utf8-phase-table
  utf8-phase-step
  utf8-phase-valid-token?
  utf8-phase-run-tokens
  ;; Exact 0-KL hard masking (strictly on draft `q`, NEVER target `p`!)
  mask-draft-probs-utf8
  mask-draft-probs-utf8!
  ;; Byte-level BPE helper, lexicographical comparator & dynamic loader
  byte-bpe-string->u8vector
  u8vector-lex<?
  (struct-out vocab-phase-stats)
  analyze-vocab-phase-stats
  load-hf-tokenizer-vocab-bytes
  ;; Maximal-Munch BPE coalescer & dual-hypothesis tree forking
  (struct-out bpe-coalesce-index)
  (struct-out dual-hypothesis-plan)
  build-bpe-coalesce-index
  bpe-maximal-munch-coalesce
  bpe-dual-hypothesis-fork
  ;; Pointer-free flat 6-array Vocab Atlas (directly bindable to `___PERM` `.o1`)
  +flat-vocab-slot-limit+
  (struct-out flat-vocab-atlas)
  make-flat-vocab-atlas-from-arrays
  build-flat-vocab-atlas
  flat-vocab-validate-atlas-fast
  flat-vocab-validate-atlas
  flat-vocab-token-bytes-equal?
  flat-vocab-lookup-slice
  flat-vocab-phase-step
  flat-vocab-valid-token?
  flat-vocab-first-byte-range
  flat-vocab-maximal-munch-into!
  flat-vocab-maximal-munch-coalesce
  ;; Genuine POO Normalizer Prototype
  UtfBpeNormalizer.
  make-utf8-bpe-normalizer
  make-utf-bpe-normalizer-from-atlas)

(def +utf8-phase-invalid-bit+  #x80)
(def +utf8-phase-all-cont-bit+ #x40)
;; 60-bit fixnum upper bound (`2^52`) guaranteeing zero Bignum allocation on `##u64vector-ref`
(def +flat-vocab-slot-limit+   4503599627370496)

(def (pack-utf8-phase invalid? all-cont? lead-need trail-debt)
  (fxior (if invalid? +utf8-phase-invalid-bit+ 0)
         (if all-cont? +utf8-phase-all-cont-bit+ 0)
         (fxarithmetic-shift (fxand lead-need 3) 4)
         (fxand trail-debt 3)))

(def (utf8-phase-invalid? (ph : :fixnum))
  (not (fx= (fxand ph +utf8-phase-invalid-bit+) 0)))

(def (utf8-phase-all-cont? (ph : :fixnum))
  (not (fx= (fxand ph +utf8-phase-all-cont-bit+) 0)))

(def (utf8-phase-lead-need (ph : :fixnum))
  (fxand (fxarithmetic-shift-right ph 4) 3))

(def (utf8-phase-trail-debt (ph : :fixnum))
  (fxand ph 3))

(def (%utf8-cont-byte? (b : :fixnum))
  (fx= (fxand b #xC0) #x80))

;; Check if `bs[off .. len)` is a valid truncated trailing prefix of a single
;; Unicode scalar value by padding `1..3` continuation bytes and delegating
;; full RFC 3629 Table 3-7 verification to `:std/encoding/utf8`.
(def (%trailing-utf8-debt (bs : :u8vector) (off : :fixnum) (len : :fixnum))
  (let ((rem (fx- len off)))
    (if (or (fx<= rem 0) (fx> rem 3))
      #f
      (let* ((b0  (##u8vector-ref bs off))
             (pad1 (cond ((fx= b0 #xE0) #xA0)
                         ((fx= b0 #xF4) #x80)
                         (else #x9F)))
             (buf (make-u8vector 4 #x80)))
        (subu8vector-move! bs off len buf 0)
        (when (fx= rem 1) (##u8vector-set! buf 1 pad1))
        (let try ((d 1))
          (if (or (fx> d 3) (fx> (fx+ rem d) 4))
            #f
            (let ((ok? (with-catch
                         (lambda (e) (if (utf8-error? e) #f (raise e)))
                         (lambda () (fx= (utf8-decoded-length buf 0 (fx+ rem d)) 1)))))
              (if ok? d (try (fx+ d 1))))))))))

;; Classify any token byte sequence `u8vector` into a 1-byte phase descriptor.
(def (classify-utf8-bytes (bs : :u8vector))
  (let ((len (##u8vector-length bs)))
    (if (fx= len 0)
      (pack-utf8-phase #f #f 0 0)
      (let lead-lp ((lead 0))
        (if (and (fx< lead len) (%utf8-cont-byte? (##u8vector-ref bs lead)))
          (lead-lp (fx+ lead 1))
          (cond
           ((fx> lead 3)
            (pack-utf8-phase #t #f 0 0))
           ((fx= lead len)
            (pack-utf8-phase #f #t lead 0))
           (else
            (let ((fail-off
                   (with-catch
                     (lambda (e) (if (utf8-error? e) (UTF8Error-offset e) (raise e)))
                     (lambda () (utf8-decoded-length bs lead len) #f))))
              (if (not fail-off)
                (pack-utf8-phase #f #f lead 0)
                (let ((debt (%trailing-utf8-debt bs fail-off len)))
                  (if debt
                    (pack-utf8-phase #f #f lead debt)
                    (pack-utf8-phase #t #f 0 0))))))))))))

;; Dynamically build flat `u8vector[vocab_size]` (1 byte/token).
(def (build-utf8-phase-table (vocab-bytes-vec : :vector))
  (let* ((n   (##vector-length vocab-bytes-vec))
         (tbl (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) tbl)
      (let ((entry (##vector-ref vocab-bytes-vec i)))
        (##u8vector-set! tbl i
          (if (u8vector? entry)
            (classify-utf8-bytes entry)
            (pack-utf8-phase #f #f 0 0)))))))

;; O(1) zero-allocation fixnum phase transition: returns next debt (0..3) or `#f`.
(def (utf8-phase-step (prev-debt : :fixnum) (ph : :fixnum))
  (cond
   ((not (fx= (fxand ph #x80) 0)) #f)
   ((not (fx= (fxand ph #x40) 0))
    (let ((need (fxand (fxarithmetic-shift-right ph 4) 3)))
      (and (fx> need 0) (fx<= need prev-debt) (fx- prev-debt need))))
   (else
    (and (fx= (fxand (fxarithmetic-shift-right ph 4) 3) prev-debt)
         (fxand ph 3)))))

(def (utf8-phase-valid-token? (phase-tbl : :u8vector) (prev-debt : :fixnum) (tok-id : :fixnum))
  (and (fx>= tok-id 0)
       (fx< tok-id (##u8vector-length phase-tbl))
       (not (not (utf8-phase-step prev-debt (##u8vector-ref phase-tbl tok-id))))))

(def (utf8-phase-run-tokens (phase-tbl : :u8vector) (init-debt : :fixnum) tok-ids)
  (let ((n (##u8vector-length phase-tbl)))
    (let lp ((xs tok-ids) (d init-debt))
      (if (null? xs)
        d
        (let ((tid (car xs)))
          (and (fixnum? tid) (fx>= tid 0) (fx< tid n)
               (let ((nd (utf8-phase-step d (##u8vector-ref phase-tbl tid))))
                 (and nd (lp (cdr xs) nd)))))))))

;; Hard UTF-8 draft masking (`q_mask[i] = 0` for illegal transitions).
;; NEVER modifies target `p` — preserves exact `KL(P_out || p) = 0`.
(def (mask-draft-probs-utf8! (q-vec : :vector) (phase-tbl : :u8vector) (prev-debt : :fixnum))
  (let ((n (fxmin (##vector-length q-vec) (##u8vector-length phase-tbl))))
    (let lp ((i 0) (masked 0))
      (if (fx>= i n)
        masked
        (if (utf8-phase-step prev-debt (##u8vector-ref phase-tbl i))
          (lp (fx+ i 1) masked)
          (let ((v (##vector-ref q-vec i)))
            (##vector-set! q-vec i 0)
            (lp (fx+ i 1)
                (if (if (flonum? v) (fl> v 0.0) (and (fixnum? v) (fx> v 0)))
                  (fx+ masked 1)
                  masked))))))))

(def (mask-draft-probs-utf8 (q-vec : :vector) (phase-tbl : :u8vector) (prev-debt : :fixnum))
  (let* ((out (vector-copy q-vec))
         (cnt (mask-draft-probs-utf8! out phase-tbl prev-debt)))
    (values out cnt)))

;; ByteLevel BPE inverse map preserving raw incomplete UTF-8 byte fragments.
(def +gpt2-unicode->byte+
  (let ((ht (make-hash-table))
        (direct (make-u8vector 256 0))
        (extra 0))
    (do ((b 33  (fx+ b 1))) ((fx> b 126)) (##u8vector-set! direct b 1))
    (do ((b 161 (fx+ b 1))) ((fx> b 172)) (##u8vector-set! direct b 1))
    (do ((b 174 (fx+ b 1))) ((fx> b 255)) (##u8vector-set! direct b 1))
    (do ((b 0   (fx+ b 1))) ((fx= b 256) ht)
      (if (fx= (##u8vector-ref direct b) 1)
        (hash-put! ht b b)
        (begin (hash-put! ht (fx+ 256 extra) b)
               (set! extra (fx+ extra 1)))))))

(def (byte-bpe-string->u8vector (s : :string))
  (let* ((n   (string-length s))
         (out (make-u8vector n 0)))
    (let lp ((i 0))
      (if (fx>= i n)
        out
        (let ((b (hash-get +gpt2-unicode->byte+ (char->integer (string-ref s i)))))
          (if b
            (begin (##u8vector-set! out i b) (lp (fx+ i 1)))
            (utf8-encode s)))))))

;; Zero-allocation lexicographical bytevector comparator.
(def (u8vector-lex<? (a : :u8vector) (b : :u8vector))
  (let* ((na (##u8vector-length a))
         (nb (##u8vector-length b))
         (m  (fxmin na nb)))
    (let lp ((i 0))
      (if (fx>= i m)
        (fx< na nb)
        (let ((ba (##u8vector-ref a i))
              (bb (##u8vector-ref b i)))
          (cond
           ((fx< ba bb) #t)
           ((fx> ba bb) #f)
           (else (lp (fx+ i 1)))))))))

;; -------------------------------------------------------------------------
;; Real-Vocab Statistics & HuggingFace `tokenizer.json` Dynamic Loader
;; -------------------------------------------------------------------------

(defstruct vocab-phase-stats
  (vocab-size incomplete-count lead-cont-count trail-debt-count
   all-cont-count invalid-count cjk-1char-count cjk-2plus-count)
  transparent: #t)

(def (%cjk-char? (ch : :char))
  (let ((cp (char->integer ch)))
    (or (and (fx>= cp #x4E00) (fx<= cp #x9FFF))
        (and (fx>= cp #x3400) (fx<= cp #x4DBF))
        (and (fx>= cp #x20000) (fx<= cp #x2CEAF)))))

(def (%pure-cjk-char-count (bs : :u8vector))
  (let* ((s (utf8-decode bs))
         (n (string-length s)))
    (if (fx= n 0)
      0
      (let lp ((i 0))
        (cond
         ((fx>= i n) n)
         ((%cjk-char? (string-ref s i)) (lp (fx+ i 1)))
         (else -1))))))

(def (analyze-vocab-phase-stats (vocab-bytes-vec : :vector) (phase-tbl : :u8vector))
  (let ((n (##vector-length vocab-bytes-vec))
        (inc 0) (lc 0) (td 0) (ac 0) (inv 0) (c1 0) (c2 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((ph   (##u8vector-ref phase-tbl i))
             (inv? (utf8-phase-invalid? ph))
             (ac?  (utf8-phase-all-cont? ph))
             (ln   (utf8-phase-lead-need ph))
             (tr   (utf8-phase-trail-debt ph)))
        (when inv? (set! inv (fx+ inv 1)))
        (when ac?  (set! ac  (fx+ ac 1)))
        (when (fx> ln 0) (set! lc (fx+ lc 1)))
        (when (fx> tr 0) (set! td (fx+ td 1)))
        (if (or inv? ac? (fx> ln 0) (fx> tr 0))
          (set! inc (fx+ inc 1))
          (let ((bs (##vector-ref vocab-bytes-vec i)))
            (when (and (u8vector? bs) (fx> (##u8vector-length bs) 0))
              (let ((cc (%pure-cjk-char-count bs)))
                (cond ((fx= cc 1) (set! c1 (fx+ c1 1)))
                      ((fx>= cc 2) (set! c2 (fx+ c2 1))))))))))
    (make-vocab-phase-stats n inc lc td ac inv c1 c2)))

(def (%json-field-get obj key-str)
  (let ((pair (assoc key-str (json->alist obj))))
    (and pair (cdr pair))))

(def (load-hf-tokenizer-vocab-bytes (path : :string) (padded-size 0))
  (let* ((root  (host-storage-call-with-input-file path read-json))
         (model (and root (%json-field-get root "model")))
         (vocab (and model (%json-field-get model "vocab"))))
    (unless vocab
      (error "Invalid HuggingFace tokenizer.json: missing model.vocab" path))
    (let ((entries (json->alist vocab))
          (max-id  -1))
      (for-each (lambda (entry)
                  (let ((id (cdr entry)))
                    (when (and (fixnum? id) (fx> id max-id))
                      (set! max-id id))))
                entries)
      (let* ((size (max (fx+ max-id 1) padded-size))
             (vec  (make-vector size #f)))
        (for-each (lambda (entry)
                    (let ((tok-str (car entry))
                          (id      (cdr entry)))
                      (when (and (string? tok-str) (fixnum? id) (fx>= id 0) (fx< id size))
                        (##vector-set! vec id (byte-bpe-string->u8vector tok-str)))))
                  entries)
        vec))))

;; -------------------------------------------------------------------------
;; Maximal-Munch BPE Coalescer & Dual-Hypothesis Forking
;; -------------------------------------------------------------------------

(defstruct bpe-coalesce-index
  (bytes->id vocab-bytes max-tok-len)
  transparent: #t)

(defstruct dual-hypothesis-plan
  (canonical-toks split-branches raw-bytes canonical-bytes byte-roundtrip-ok? freed-slots)
  transparent: #t)

(def (build-bpe-coalesce-index (vocab-bytes-vec : :vector) (max-len-cap 64))
  (let ((ht (make-hash-table))
        (n  (##vector-length vocab-bytes-vec))
        (ml 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (make-bpe-coalesce-index ht vocab-bytes-vec ml))
      (let ((bs (##vector-ref vocab-bytes-vec i)))
        (when (and (u8vector? bs)
                   (fx> (##u8vector-length bs) 0)
                   (fx<= (##u8vector-length bs) max-len-cap))
          (unless (hash-get ht bs) (hash-put! ht bs i))
          (when (fx> (##u8vector-length bs) ml)
            (set! ml (##u8vector-length bs))))))))

(def (bpe-maximal-munch-coalesce (idx : bpe-coalesce-index) (raw-bytes : :u8vector))
  (let* ((ht  (bpe-coalesce-index-bytes->id idx))
         (ml  (bpe-coalesce-index-max-tok-len idx))
         (len (##u8vector-length raw-bytes)))
    (let outer ((pos 0) (acc '()))
      (if (fx>= pos len)
        (values (reverse acc) #t)
        (let try-len ((k (fxmin ml (fx- len pos))))
          (if (fx<= k 0)
            (values (reverse acc) #f)
            (let ((tid (hash-get ht (subu8vector raw-bytes pos (fx+ pos k)))))
              (if tid (outer (fx+ pos k) (cons tid acc)) (try-len (fx- k 1))))))))))

(def (%decode-toks-to-bytes (vocab-bytes : :vector) toks)
  (u8vector-concatenate
    (map (lambda (t) (or (##vector-ref vocab-bytes t) (make-u8vector 0))) toks)))

(def (bpe-dual-hypothesis-fork (idx : bpe-coalesce-index)
                               src-bytes-list
                               (max-split-branches 1))
  (let* ((ht  (bpe-coalesce-index-bytes->id idx))
         (vb  (bpe-coalesce-index-vocab-bytes idx))
         (m   (length src-bytes-list))
         (raw (u8vector-concatenate src-bytes-list)))
    (let-values (((canon ok-c?) (bpe-maximal-munch-coalesce idx raw)))
      (let* ((c-bytes (%decode-toks-to-bytes vb canon))
             (c-rt?   (and ok-c? (equal? raw c-bytes)))
             (freed   (max 0 (- m (length canon))))
             (split-ids
              (let slp ((xs src-bytes-list) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((tid (hash-get ht (car xs))))
                    (and tid (slp (cdr xs) (cons tid acc)))))))
             (splits
              (if (and (> max-split-branches 0)
                       split-ids
                       (not (equal? split-ids canon))
                       (equal? raw (%decode-toks-to-bytes vb split-ids)))
                (list split-ids)
                '())))
        (make-dual-hypothesis-plan canon splits raw c-bytes c-rt? freed)))))

;; -------------------------------------------------------------------------
;; Pointer-Free Flat 6-Array Vocab Atlas (Directly Bindable to `___PERM` `.o1`)
;; -------------------------------------------------------------------------
;; Memory layout (zero internal pointers — only 6 base pointers total):
;;   1. `vocab-bytes` (`u8vector`):  concatenated raw token byte pool
;;   2. `vocab-offs` (`u32vector`):  length `V + 1`, monotonic byte offsets
;;   3. `phase-table` (`u8vector`):  length `V`, 1-byte UTF-8 phase per token
;;   4. `bpe-hash-slots` (`u64vector`): power-of-two open-addressed table packing
;;      `(tag28 << 24) | (tok-id + 1)` — strictly `< 2^52 < 2^60` (zero Bignums!)
;;   5. `first-byte-csr-offs` (`u32vector`): length `257`, CSR offsets per byte
;;   6. `first-byte-csr-ids` (`u32vector`):  token IDs grouped by first byte

(defstruct flat-vocab-atlas
  ((vocab-size          : :fixnum)
   (max-tok-len         : :fixnum)
   (vocab-bytes         : :u8vector)
   (vocab-offs          : :u32vector)
   (phase-table         : :u8vector)
   (bpe-hash-slots      : :u64vector)
   (first-byte-csr-offs : :u32vector)
   (first-byte-csr-ids  : :u32vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#flat-vocab-atlas)

(def (%next-pow2-min2 (n : :fixnum))
  (let lp ((p 2))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

;; 32-bit FNV-1a slice hash computed strictly in 60-bit fixnums (0 B/op).
(def (%hash-u8-slice (bs : :u8vector) (off : :fixnum) (len : :fixnum))
  (let ((end (fx+ off len)))
    (let lp ((i off) (h #x811C9DC5))
      (if (fx>= i end)
        h
        (lp (fx+ i 1)
            (fxand (fx* (fxxor h (##u8vector-ref bs i)) 16777619)
                   #xFFFFFFFF))))))

(def (%pack-bpe-slot (h : :fixnum) (tok-id : :fixnum))
  (let ((tag28 (fxand (fxarithmetic-shift-right h 4) #x0FFFFFFF)))
    (fxior (fxarithmetic-shift-left tag28 24)
           (fx+ tok-id 1))))

(def (make-flat-vocab-atlas-from-arrays (vocab-size : :fixnum)
                                        (max-tok-len : :fixnum)
                                        (vocab-bytes : :u8vector)
                                        (vocab-offs : :u32vector)
                                        (phase-table : :u8vector)
                                        (bpe-hash-slots : :u64vector)
                                        (first-byte-csr-offs : :u32vector)
                                        (first-byte-csr-ids : :u32vector))
  (make-flat-vocab-atlas vocab-size max-tok-len vocab-bytes vocab-offs
                         phase-table bpe-hash-slots
                         first-byte-csr-offs first-byte-csr-ids))

(def (flat-vocab-token-bytes-equal? (atlas : flat-vocab-atlas)
                                    (tok-id : :fixnum)
                                    (raw : :u8vector)
                                    (off : :fixnum)
                                    (len : :fixnum))
  (let* ((offs (flat-vocab-atlas-vocab-offs atlas))
         (t-start (##u32vector-ref offs tok-id))
         (t-end   (##u32vector-ref offs (fx+ tok-id 1))))
    (if (not (fx= (fx- t-end t-start) len))
      #f
      (let ((pool (flat-vocab-atlas-vocab-bytes atlas)))
        (let lp ((k 0))
          (cond
           ((fx>= k len) #t)
           ((fx= (##u8vector-ref pool (fx+ t-start k))
                 (##u8vector-ref raw (fx+ off k)))
            (lp (fx+ k 1)))
           (else #f)))))))

;; O(1) expected, strictly 0 B/op zero-allocation open-addressed BPE lookup.
(def (flat-vocab-lookup-slice (atlas : flat-vocab-atlas)
                              (raw : :u8vector)
                              (off : :fixnum)
                              (len : :fixnum))
  (let* ((slots (flat-vocab-atlas-bpe-hash-slots atlas))
         (cap   (##u64vector-length slots))
         (mask  (fx- cap 1))
         (h     (%hash-u8-slice raw off len))
         (tag28 (fxand (fxarithmetic-shift-right h 4) #x0FFFFFFF)))
    (let lp ((idx (fxand h mask)) (probes 0))
      (if (fx>= probes cap)
        #f
        (let ((val (##u64vector-ref slots idx)))
          (cond
           ((fx= val 0) #f)
           ((fx= (fxarithmetic-shift-right val 24) tag28)
            (let ((tid (fx- (fxand val #xFFFFFF) 1)))
              (if (flat-vocab-token-bytes-equal? atlas tid raw off len)
                tid
                (lp (fxand (fx+ idx 1) mask) (fx+ probes 1)))))
           (else
            (lp (fxand (fx+ idx 1) mask) (fx+ probes 1)))))))))

(def (build-flat-vocab-atlas (vocab-bytes-vec : :vector) (max-len-cap 64))
  (let* ((v (##vector-length vocab-bytes-vec))
         (offs (make-u32vector (fx+ v 1) 0))
         (phase-tbl (build-utf8-phase-table vocab-bytes-vec))
         (first-counts (make-u32vector 256 0))
         (total-bytes 0)
         (non-empty 0)
         (ml 0))
    ;; Pass 1: total byte length, offsets, max-tok-len, first-byte histogram
    (do ((i 0 (fx+ i 1))) ((fx>= i v))
      (##u32vector-set! offs i total-bytes)
      (let ((bs (##vector-ref vocab-bytes-vec i)))
        (when (and (u8vector? bs) (fx> (##u8vector-length bs) 0))
          (let ((len (##u8vector-length bs)))
            (set! total-bytes (fx+ total-bytes len))
            (set! non-empty (fx+ non-empty 1))
            (let ((b0 (##u8vector-ref bs 0)))
              (##u32vector-set! first-counts b0
                                (fx+ (##u32vector-ref first-counts b0) 1)))
            (when (and (fx<= len max-len-cap) (fx> len ml))
              (set! ml len))))))
    (##u32vector-set! offs v total-bytes)
    ;; Pass 2: flatten token bytes + build first-byte CSR
    (let* ((pool (make-u8vector total-bytes 0))
           (csr-offs (make-u32vector 257 0))
           (csr-cursor (make-u32vector 256 0))
           (csr-ids (make-u32vector non-empty 0))
           (cap (%next-pow2-min2 (fxmax 4 (fx* (fx+ non-empty 1) 2))))
           (mask (fx- cap 1))
           (slots (make-u64vector cap 0)))
      (let ((acc 0))
        (do ((b 0 (fx+ b 1))) ((fx>= b 256))
          (##u32vector-set! csr-offs b acc)
          (##u32vector-set! csr-cursor b acc)
          (set! acc (fx+ acc (##u32vector-ref first-counts b))))
        (##u32vector-set! csr-offs 256 acc))
      (do ((i 0 (fx+ i 1))) ((fx>= i v))
        (let ((bs (##vector-ref vocab-bytes-vec i)))
          (when (and (u8vector? bs) (fx> (##u8vector-length bs) 0))
            (let ((dst (##u32vector-ref offs i))
                  (len (##u8vector-length bs))
                  (b0  (##u8vector-ref bs 0)))
              (subu8vector-move! bs 0 len pool dst)
              (let ((cpos (##u32vector-ref csr-cursor b0)))
                (##u32vector-set! csr-ids cpos i)
                (##u32vector-set! csr-cursor b0 (fx+ cpos 1)))))))
      (let ((atlas (make-flat-vocab-atlas v ml pool offs phase-tbl
                                          slots csr-offs csr-ids)))
        ;; Pass 3: populate 60-bit fixnum open-addressed BPE table (first-id wins)
        (do ((i 0 (fx+ i 1))) ((fx>= i v) atlas)
          (let* ((t-start (##u32vector-ref offs i))
                 (t-end   (##u32vector-ref offs (fx+ i 1)))
                 (len     (fx- t-end t-start)))
            (when (and (fx> len 0) (fx<= len max-len-cap))
              (let* ((h     (%hash-u8-slice pool t-start len))
                     (tag28 (fxand (fxarithmetic-shift-right h 4) #x0FFFFFFF))
                     (entry (%pack-bpe-slot h i)))
                (let insert ((idx (fxand h mask)))
                  (let ((cur (##u64vector-ref slots idx)))
                    (cond
                     ((fx= cur 0)
                      (##u64vector-set! slots idx entry))
                     ((and (fx= (fxarithmetic-shift-right cur 24) tag28)
                           (flat-vocab-token-bytes-equal?
                             atlas (fx- (fxand cur #xFFFFFF) 1) pool t-start len))
                      ;; Duplicate byte sequence: preserve lowest token ID
                      (void))
                     (else
                      (insert (fxand (fx+ idx 1) mask))))))))))))))

(def (flat-vocab-validate-atlas-fast (atlas : flat-vocab-atlas))
  (let* ((v     (flat-vocab-atlas-vocab-size atlas))
         (pool  (flat-vocab-atlas-vocab-bytes atlas))
         (offs  (flat-vocab-atlas-vocab-offs atlas))
         (ptbl  (flat-vocab-atlas-phase-table atlas))
         (slots (flat-vocab-atlas-bpe-hash-slots atlas))
         (coffs (flat-vocab-atlas-first-byte-csr-offs atlas))
         (cids  (flat-vocab-atlas-first-byte-csr-ids atlas))
         (cap   (##u64vector-length slots))
         (plen  (##u8vector-length pool)))
    (and (fx>= v 0)
         (fx= (##u32vector-length offs) (fx+ v 1))
         (fx= (##u8vector-length ptbl) v)
         (fx= (##u32vector-length coffs) 257)
         (fx>= cap 2)
         (fx= (fxand cap (fx- cap 1)) 0)
         (fx= (##u32vector-ref offs 0) 0)
         (fx= (##u32vector-ref offs v) plen)
         (fx= (##u32vector-ref coffs 0) 0)
         (fx= (##u32vector-ref coffs 256) (##u32vector-length cids)))))

(def (flat-vocab-validate-atlas (atlas : flat-vocab-atlas))
  (let* ((v       (flat-vocab-atlas-vocab-size atlas))
         (offs    (flat-vocab-atlas-vocab-offs atlas))
         (slots   (flat-vocab-atlas-bpe-hash-slots atlas))
         (coffs   (flat-vocab-atlas-first-byte-csr-offs atlas))
         (cap     (##u64vector-length slots)))
    (and (flat-vocab-validate-atlas-fast atlas)
         (let check-offs ((i 0))
           (or (fx>= i v)
               (and (fx<= (##u32vector-ref offs i) (##u32vector-ref offs (fx+ i 1)))
                    (check-offs (fx+ i 1)))))
         (let check-csr ((b 0))
           (or (fx>= b 256)
               (and (fx<= (##u32vector-ref coffs b) (##u32vector-ref coffs (fx+ b 1)))
                    (check-csr (fx+ b 1)))))
         (let check-slots ((i 0))
           (or (fx>= i cap)
               (let ((val (##u64vector-ref slots i)))
                 (and (fixnum? val)
                      (fx>= val 0)
                      (fx< val +flat-vocab-slot-limit+)
                      (check-slots (fx+ i 1)))))))))

(def (flat-vocab-phase-step (atlas : flat-vocab-atlas) (prev-debt : :fixnum) (tok-id : :fixnum))
  (let ((ptbl (flat-vocab-atlas-phase-table atlas)))
    (and (fx>= tok-id 0)
         (fx< tok-id (##u8vector-length ptbl))
         (utf8-phase-step prev-debt (##u8vector-ref ptbl tok-id)))))

(def (flat-vocab-valid-token? (atlas : flat-vocab-atlas) (prev-debt : :fixnum) (tok-id : :fixnum))
  (not (not (flat-vocab-phase-step atlas prev-debt tok-id))))

(def (flat-vocab-first-byte-range (atlas : flat-vocab-atlas) (byte-val : :fixnum))
  (let ((coffs (flat-vocab-atlas-first-byte-csr-offs atlas)))
    (if (and (fx>= byte-val 0) (fx< byte-val 256))
      (values (##u32vector-ref coffs byte-val)
              (##u32vector-ref coffs (fx+ byte-val 1)))
      (values 0 0))))

;; Zero-allocation Maximal-Munch into caller-provided `s32vector`.
(def (flat-vocab-maximal-munch-into! (atlas : flat-vocab-atlas)
                                     (raw-bytes : :u8vector)
                                     (out-ids : :s32vector))
  (let ((ml  (flat-vocab-atlas-max-tok-len atlas))
        (len (##u8vector-length raw-bytes))
        (cap (##s32vector-length out-ids)))
    (let outer ((pos 0) (cnt 0))
      (if (fx>= pos len)
        (values cnt #t)
        (if (fx>= cnt cap)
          (values cnt #f)
          (let try-len ((k (fxmin ml (fx- len pos))))
            (if (fx<= k 0)
              (values cnt #f)
              (let ((tid (flat-vocab-lookup-slice atlas raw-bytes pos k)))
                (if tid
                  (begin
                    (##s32vector-set! out-ids cnt tid)
                    (outer (fx+ pos k) (fx+ cnt 1)))
                  (try-len (fx- k 1)))))))))))

(def (flat-vocab-maximal-munch-coalesce (atlas : flat-vocab-atlas) (raw-bytes : :u8vector))
  (let ((ml  (flat-vocab-atlas-max-tok-len atlas))
        (len (##u8vector-length raw-bytes)))
    (let outer ((pos 0) (acc '()))
      (if (fx>= pos len)
        (values (reverse acc) #t)
        (let try-len ((k (fxmin ml (fx- len pos))))
          (if (fx<= k 0)
            (values (reverse acc) #f)
            (let ((tid (flat-vocab-lookup-slice atlas raw-bytes pos k)))
              (if tid
                (outer (fx+ pos k) (cons tid acc))
                (try-len (fx- k 1))))))))))

;; -------------------------------------------------------------------------
;; Genuine POO Normalizer Prototype (`Std.Algorithms` Engine)
;; -------------------------------------------------------------------------

(.def (UtfBpeNormalizer. self [AlgorithmEngineBase.])
  feature-name:        'utf-bpe-normalizer
  implementation-name: 'byte-phase-automaton-and-flat-bpe-atlas
  vocab-size:          0
  phase-table:         (make-u8vector 0)
  coalesce-idx:        #f
  flat-atlas:          #f
  .step-debt:
  (lambda (prev-debt tok-id)
    (let ((tbl (.@ self phase-table)))
      (and (fx>= tok-id 0) (fx< tok-id (##u8vector-length tbl))
           (utf8-phase-step prev-debt (##u8vector-ref tbl tok-id)))))
  .valid-token?:
  (lambda (prev-debt tok-id)
    (utf8-phase-valid-token? (.@ self phase-table) prev-debt tok-id))
  .mask-draft!:
  (lambda (q-vec prev-debt)
    (mask-draft-probs-utf8! q-vec (.@ self phase-table) prev-debt))
  .fork-dual-hypothesis:
  (lambda (src-bytes-list (max-splits 1))
    (bpe-dual-hypothesis-fork (.@ self coalesce-idx) src-bytes-list max-splits))
  .lookup-slice:
  (lambda (raw-bytes off len)
    (let ((atlas (.@ self flat-atlas)))
      (and atlas (flat-vocab-lookup-slice atlas raw-bytes off len))))
  .coalesce-into!:
  (lambda (raw-bytes out-ids)
    (let ((atlas (.@ self flat-atlas)))
      (if atlas
        (flat-vocab-maximal-munch-into! atlas raw-bytes out-ids)
        (values 0 #f)))))

(def (make-utf8-bpe-normalizer (vocab-bytes-vec : :vector) (max-len-cap 64))
  (let ((atlas (build-flat-vocab-atlas vocab-bytes-vec max-len-cap)))
    (.+ UtfBpeNormalizer.
        (.o vocab-size:   (##vector-length vocab-bytes-vec)
            phase-table:  (flat-vocab-atlas-phase-table atlas)
            coalesce-idx: (build-bpe-coalesce-index vocab-bytes-vec max-len-cap)
            flat-atlas:   atlas))))

(def (make-utf-bpe-normalizer-from-atlas (atlas : flat-vocab-atlas))
  (.+ UtfBpeNormalizer.
      (.o vocab-size:   (flat-vocab-atlas-vocab-size atlas)
          phase-table:  (flat-vocab-atlas-phase-table atlas)
          coalesce-idx: #f
          flat-atlas:   atlas)))

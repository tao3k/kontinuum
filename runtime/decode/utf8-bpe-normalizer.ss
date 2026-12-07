;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dynamic UTF-8 Byte-Phase Automaton & Dual-Hypothesis Maximal-Munch BPE
;;; Coalescer (`runtime/decode/utf8-bpe-normalizer.ss`, ADR-0154, REQ-MPLAT-5).
;;;
;;; Reuses Gerbil v0.19 stdlib directly (zero reinvented UTF-8/JSON/bytevec):
;;;   - `:std/encoding/utf8` (`utf8-encode`, `utf8-decode`, `utf8-decoded-length`,
;;;     `utf8-error?`, `UTF8Error-offset`) for all RFC 3629 / Unicode Table 3-7
;;;     validation and scalar-value decoding.
;;;   - `:std/encoding/json` (`read-json`) for dynamic HuggingFace `tokenizer.json`.
;;;   - Built-in `u8vector-concatenate` and `equal?` for bytevector ops.
;;;
;;; Only adds what stdlib lacks: the 1-byte cross-token *incomplete* UTF-8 phase
;;; descriptor (`bit7=invalid`, `bit6=all-cont`, `bits5..4=lead-need`,
;;; `bits1..0=trail-debt`) plus Maximal-Munch dual-hypothesis BPE forking.
;;;
;;; Formal Grounding:
;;;   - Lean 4: `dev/proofs/lean/PlasCjkMultiPlatformSafety.lean` (Thms 1-16)
;;;   - Quint:  `dev/proofs/quint/plas-cjk-multiplatform/` (inv1-inv7)

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :std/encoding/utf8
                 utf8-encode utf8-decode utf8-decoded-length
                 utf8-error? UTF8Error-offset)
        (only-in :std/encoding/json/util read-json json->alist))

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
  ;; Genuine POO Normalizer prototype
  Utf8BpeNormalizer.
  make-utf8-bpe-normalizer)

(def +utf8-phase-invalid-bit+  #x80)
(def +utf8-phase-all-cont-bit+ #x40)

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
;; full RFC 3629 Table 3-7 verification to `:std/encoding/utf8`'s `utf8-decoded-length`.
(def (%trailing-utf8-debt (bs : :u8vector) (off : :fixnum) (len : :fixnum))
  (let ((rem (fx- len off)))
    (if (or (fx<= rem 0) (fx> rem 3))
      #f
      (let* ((b0  (u8vector-ref bs off))
             (pad1 (cond ((fx= b0 #xE0) #xA0)
                         ((fx= b0 #xF4) #x80)
                         (else #x9F)))
             (buf (make-u8vector 4 #x80)))
        (subu8vector-move! bs off len buf 0)
        (when (fx= rem 1) (u8vector-set! buf 1 pad1))
        (let try ((d 1))
          (if (or (fx> d 3) (fx> (fx+ rem d) 4))
            #f
            (let ((ok? (with-catch
                         (lambda (e) (if (utf8-error? e) #f (raise e)))
                         (lambda () (fx= (utf8-decoded-length buf 0 (fx+ rem d)) 1)))))
              (if ok? d (try (fx+ d 1))))))))))

;; Classify any token byte sequence `u8vector` into a 1-byte phase descriptor,
;; delegating 100% of internal UTF-8 validation to `:std/encoding/utf8`.
(def (classify-utf8-bytes (bs : :u8vector))
  (let ((len (u8vector-length bs)))
    (if (fx= len 0)
      (pack-utf8-phase #f #f 0 0)
      (let lead-lp ((lead 0))
        (if (and (fx< lead len) (%utf8-cont-byte? (u8vector-ref bs lead)))
          (lead-lp (fx+ lead 1))
          (cond
           ((fx> lead 3)
            (pack-utf8-phase #t #f 0 0))
           ((fx= lead len)
            ;; Pure continuation fragment (1..3 bytes): set `all-cont` bit!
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

;; Dynamically build flat `u8vector[vocab_size]` (1 byte/token, NEVER hardcoded 152K!).
(def (build-utf8-phase-table (vocab-bytes-vec : :vector))
  (let* ((n   (vector-length vocab-bytes-vec))
         (tbl (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) tbl)
      (let ((entry (vector-ref vocab-bytes-vec i)))
        (u8vector-set! tbl i
          (if (u8vector? entry)
            (classify-utf8-bytes entry)
            (pack-utf8-phase #f #f 0 0)))))))

;; O(1) fixnum phase transition: returns next debt (0..3) or `#f` if illegal (Lean Thms 3-9).
(def (utf8-phase-step (prev-debt : :fixnum) (ph : :fixnum))
  (cond
   ((utf8-phase-invalid? ph) #f)
   ((utf8-phase-all-cont? ph)
    (let ((need (utf8-phase-lead-need ph)))
      (and (fx> need 0) (fx<= need prev-debt) (fx- prev-debt need))))
   (else
    (and (fx= (utf8-phase-lead-need ph) prev-debt)
         (utf8-phase-trail-debt ph)))))

(def (utf8-phase-valid-token? (phase-tbl : :u8vector) (prev-debt : :fixnum) (tok-id : :fixnum))
  (and (fx>= tok-id 0)
       (fx< tok-id (u8vector-length phase-tbl))
       (not (not (utf8-phase-step prev-debt (u8vector-ref phase-tbl tok-id))))))

(def (utf8-phase-run-tokens (phase-tbl : :u8vector) (init-debt : :fixnum) tok-ids)
  (let ((n (u8vector-length phase-tbl)))
    (let lp ((xs tok-ids) (d init-debt))
      (if (null? xs)
        d
        (let ((tid (car xs)))
          (and (fixnum? tid) (fx>= tid 0) (fx< tid n)
               (let ((nd (utf8-phase-step d (u8vector-ref phase-tbl tid))))
                 (and nd (lp (cdr xs) nd)))))))))

;; Hard UTF-8 draft masking (`q_mask[i] = 0` for illegal transitions).
;; NEVER modifies target `p` — preserves exact `KL(P_out || p) = 0` (`temp > 0`, Lean Thms 10-12).
(def (mask-draft-probs-utf8! (q-vec : :vector) (phase-tbl : :u8vector) (prev-debt : :fixnum))
  (let ((n (fxmin (vector-length q-vec) (u8vector-length phase-tbl)))
        (masked 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) masked)
      (when (not (utf8-phase-step prev-debt (u8vector-ref phase-tbl i)))
        (when (> (vector-ref q-vec i) 0)
          (set! masked (fx+ masked 1)))
        (vector-set! q-vec i 0)))))

(def (mask-draft-probs-utf8 (q-vec : :vector) (phase-tbl : :u8vector) (prev-debt : :fixnum))
  (let* ((out (vector-copy q-vec))
         (cnt (mask-draft-probs-utf8! out phase-tbl prev-debt)))
    (values out cnt)))

;; GPT-2 / HuggingFace ByteLevel BPE inverse map (not in stdlib; preserves raw
;; incomplete UTF-8 byte fragments that `char-string` FFI cannot carry losslessly).
(def +gpt2-unicode->byte+
  (let ((ht (make-hash-table))
        (direct (make-u8vector 256 0))
        (extra 0))
    (do ((b 33  (fx+ b 1))) ((fx> b 126)) (u8vector-set! direct b 1))
    (do ((b 161 (fx+ b 1))) ((fx> b 172)) (u8vector-set! direct b 1))
    (do ((b 174 (fx+ b 1))) ((fx> b 255)) (u8vector-set! direct b 1))
    (do ((b 0   (fx+ b 1))) ((fx= b 256) ht)
      (if (fx= (u8vector-ref direct b) 1)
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
            (begin (u8vector-set! out i b) (lp (fx+ i 1)))
            (utf8-encode s)))))))

;; Lexicographical bytevector order (`:std/vector/u8vector` omits `u8vector<?`).
(def (u8vector-lex<? (a : :u8vector) (b : :u8vector))
  (let* ((na (u8vector-length a))
         (nb (u8vector-length b))
         (m  (fxmin na nb)))
    (let lp ((i 0))
      (cond
       ((fx>= i m) (fx< na nb))
       ((fx< (u8vector-ref a i) (u8vector-ref b i)) #t)
       ((fx> (u8vector-ref a i) (u8vector-ref b i)) #f)
       (else (lp (fx+ i 1)))))))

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

;; Uses `:std/encoding/utf8` `utf8-decode` directly — zero manual UTF-8 bit shifts!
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
  (let ((n (vector-length vocab-bytes-vec))
        (inc 0) (lc 0) (td 0) (ac 0) (inv 0) (c1 0) (c2 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((ph   (u8vector-ref phase-tbl i))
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
          (let ((bs (vector-ref vocab-bytes-vec i)))
            (when (and (u8vector? bs) (fx> (u8vector-length bs) 0))
              (let ((cc (%pure-cjk-char-count bs)))
                (cond ((fx= cc 1) (set! c1 (fx+ c1 1)))
                      ((fx>= cc 2) (set! c2 (fx+ c2 1))))))))))
    (make-vocab-phase-stats n inc lc td ac inv c1 c2)))

(def (%json-field-get obj key-str)
  (let ((pair (assoc key-str (json->alist obj))))
    (and pair (cdr pair))))

(def (load-hf-tokenizer-vocab-bytes (path : :string) (padded-size 0))
  (let* ((root  (call-with-input-file path read-json))
         (model (and root (%json-field-get root "model")))
         (vocab (and model (%json-field-get model "vocab"))))
    (unless vocab
      (error "Invalid HuggingFace tokenizer.json: missing model.vocab" path))
    (let ((entries (json->alist vocab))
          (max-id  -1))
      (for-each (lambda (kv)
                  (let ((id (cdr kv)))
                    (when (and (fixnum? id) (fx> id max-id))
                      (set! max-id id))))
                entries)
      (let* ((size (max (fx+ max-id 1) padded-size))
             (vec  (make-vector size #f)))
        (for-each (lambda (kv)
                    (let ((tok-str (car kv))
                          (id      (cdr kv)))
                      (when (and (string? tok-str) (fixnum? id) (fx>= id 0) (fx< id size))
                        (vector-set! vec id (byte-bpe-string->u8vector tok-str)))))
                  entries)
        vec))))

;; -------------------------------------------------------------------------
;; Maximal-Munch BPE Coalescer & Dual-Hypothesis Forking (Same & Cross-Vocab)
;; -------------------------------------------------------------------------

(defstruct bpe-coalesce-index
  (bytes->id vocab-bytes max-tok-len)
  transparent: #t)

(defstruct dual-hypothesis-plan
  (canonical-toks split-branches raw-bytes canonical-bytes byte-roundtrip-ok? freed-slots)
  transparent: #t)

(def (build-bpe-coalesce-index (vocab-bytes-vec : :vector) (max-len-cap 64))
  (let ((ht (make-hash-table))
        (n  (vector-length vocab-bytes-vec))
        (ml 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (make-bpe-coalesce-index ht vocab-bytes-vec ml))
      (let ((bs (vector-ref vocab-bytes-vec i)))
        (when (and (u8vector? bs)
                   (fx> (u8vector-length bs) 0)
                   (fx<= (u8vector-length bs) max-len-cap))
          (unless (hash-get ht bs) (hash-put! ht bs i))
          (when (fx> (u8vector-length bs) ml)
            (set! ml (u8vector-length bs))))))))

(def (bpe-maximal-munch-coalesce (idx : bpe-coalesce-index) (raw-bytes : :u8vector))
  (let* ((ht  (bpe-coalesce-index-bytes->id idx))
         (ml  (bpe-coalesce-index-max-tok-len idx))
         (len (u8vector-length raw-bytes)))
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
    (map (lambda (t) (or (vector-ref vocab-bytes t) (make-u8vector 0))) toks)))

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
;; Genuine POO Normalizer Prototype
;; -------------------------------------------------------------------------

(.def (Utf8BpeNormalizer. self)
  vocab-size:   0
  phase-table:  (make-u8vector 0)
  coalesce-idx: #f
  .step-debt:
  (lambda (prev-debt tok-id)
    (let ((tbl (.@ self phase-table)))
      (and (fx>= tok-id 0) (fx< tok-id (u8vector-length tbl))
           (utf8-phase-step prev-debt (u8vector-ref tbl tok-id)))))
  .valid-token?:
  (lambda (prev-debt tok-id)
    (utf8-phase-valid-token? (.@ self phase-table) prev-debt tok-id))
  .mask-draft!:
  (lambda (q-vec prev-debt)
    (mask-draft-probs-utf8! q-vec (.@ self phase-table) prev-debt))
  .fork-dual-hypothesis:
  (lambda (src-bytes-list (max-splits 1))
    (bpe-dual-hypothesis-fork (.@ self coalesce-idx) src-bytes-list max-splits)))

(def (make-utf8-bpe-normalizer (vocab-bytes-vec : :vector) (max-len-cap 64))
  (.+ Utf8BpeNormalizer.
      (.o vocab-size:   (vector-length vocab-bytes-vec)
          phase-table:  (build-utf8-phase-table vocab-bytes-vec)
          coalesce-idx: (build-bpe-coalesce-index vocab-bytes-vec max-len-cap))))

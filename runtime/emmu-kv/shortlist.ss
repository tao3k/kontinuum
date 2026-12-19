;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; EMMU-KV Lineage-Coupled Prompt KV Sync & Dynamic 8K Vocab Shortlist
;;; (`runtime/emmu-kv/shortlist.ss`, ADR-0158, REQ-EMMU-SL-1..4).
;;;
;;; Strictly hardware-agnostic across all 6 backends (`metal`, `cuda`, `rocm`,
;;; `ascend`, `vulkan`, `cpu`): parameterized via `AcceleratorProfileContract`.
;;; Zero per-wave heap hash tables: uses a generation-stamped flat `u32vector`
;;; membership stamp array for O(|S|) deterministic deduplication.
;;;
;;; Formally verified by `dev/proofs/lean/EmmuShortlistC4DiamondSafety.lean`
;;; (Theorems 1-20, 33-34) and `emmu_shortlist_c4_diamond.qnt` (inv3, inv5..9).

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :clan/poo/type define-type Record String Bool validate)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/emmu-kv/types)

(export
  +emmu-shortlist-default-cap+
  EmmuShortlistPolicyContract
  EmmuShortlistPolicyJson
  (struct-out emmu-kv-shortlist-state)
  make-emmu-kv-shortlist
  emmu-shortlist-reset!
  emmu-shortlist-set-static-core!
  emmu-shortlist-classify-utf8-bytes
  emmu-shortlist-build-ranked-core
  emmu-shortlist-seed-ranked-core!
  emmu-shortlist-record-prefix-tokens!
  emmu-shortlist-record-ast-tokens!
  emmu-shortlist-compose!
  emmu-shortlist-contains?
  emmu-shortlist-footprint-bytes
  emmu-shortlist-fits-profile?
  ;; Drafter / MTP Prompt KV lineage sync (Lean Thms 9-11)
  emmu-mtp-lineage-prefill!
  emmu-mtp-lineage-commit!
  emmu-mtp-lineage-rollback!
  emmu-mtp-lineage-in-sync?
  ;; Target-side mathematically exact certificates (Lean Thms 12-20, fail-closed!)
  emmu-shortlist-certify-greedy
  emmu-shortlist-certify-stochastic-interval
  emmu-shortlist-tail-ub-from-norms
  ;; Genuine POO prototype hierarchy (`.def` + `.+`)
  EmmuVocabShortlist.
  EmmuDraftOnlyShortlist.
  EmmuStrictCertifiedShortlist.)

(def +emmu-shortlist-default-cap+ 8192)

(define-type EmmuShortlistPolicyContract
  (Record
   name:                          [String]
   max-cap:                       [Integer]
   static-core-target:            [Integer]
   prefix-hot-target:             [Integer]
   ast-id-target:                 [Integer]
   enable-draft-mask:             [Bool]
   enable-target-greedy-cert:     [Bool]
   enable-target-stochastic-cert: [Bool]
   require-strict-fallback:       [Bool]))

(def EmmuShortlistPolicyJson
  (json-proto EmmuShortlistPolicyContract "./emmu-shortlist-policy.json"))

;; Lineage-coupled shortlist & MTP Prompt KV sync state.
;; `stamp-vec` holds monotonic `gen` values so `compose!` deduplicates in O(|S|)
;; without allocating a fresh hash table per wave!
(defstruct emmu-kv-shortlist-state
  (vocab-size       ;; fixnum V
   max-seq          ;; fixnum max context length
   cap              ;; fixnum S_max <= V (typically 8192)
   epoch            ;; fixnum monotonic lineage epoch
   spine-len        ;; fixnum main model spine position
   mtp-kv-pos       ;; fixnum drafter / MTP KV position (invariant: == spine-len)
   saved-spine      ;; fixnum checkpointed spine for wave rollback
   static-core      ;; u32vector (or #f)
   prefix-hot       ;; u32vector ring of prompt/turn tokens
   prefix-hot-len   ;; fixnum
   ast-ids          ;; u32vector of gerbil-parser AST identifier token IDs
   ast-ids-len      ;; fixnum
   packed-ids       ;; u32vector[cap] flat GPU/NPU upload buffer
   packed-len       ;; fixnum active |S| <= cap
   stamp-vec        ;; u32vector[vocab-size] generation-stamped membership
   stamp-gen        ;; fixnum current generation counter
   cert-hits        ;; fixnum telemetry
   cert-fallbacks   ;; fixnum telemetry
   draft-masks-used ;; fixnum telemetry
   )
  transparent: #t
  id: tao3k/kontinuum#emmu-kv-shortlist-state)

(def (make-emmu-kv-shortlist (vocab-size : :fixnum)
                             (max-seq : :fixnum := 2048)
                             (cap : :fixnum := +emmu-shortlist-default-cap+))
  => emmu-kv-shortlist-state
  (let* ((v (fxmax 1 vocab-size))
         (ms (fxmax 1 max-seq))
         (c (fxmin v (fxmax 1 cap))))
    (make-emmu-kv-shortlist-state
     v ms c
     0 0 0 0
     (make-u32vector 0 0)
     (make-u32vector c 0) 0
     (make-u32vector c 0) 0
     (make-u32vector c 0) 0
     (make-u32vector v 0) 0
     0 0 0)))

(def (%next-stamp! (st : emmu-kv-shortlist-state)) => :fixnum
  (let ((g (fx+ (emmu-kv-shortlist-state-stamp-gen st) 1)))
    (if (fx>= g #x3FFFFFFF)
      (begin
        (u32vector-fill! (emmu-kv-shortlist-state-stamp-vec st) 0)
        (set! (emmu-kv-shortlist-state-stamp-gen st) 1)
        1)
      (begin
        (set! (emmu-kv-shortlist-state-stamp-gen st) g)
        g))))

(def (emmu-shortlist-reset! (st : emmu-kv-shortlist-state))
  (set! (emmu-kv-shortlist-state-epoch st) (fx+ (emmu-kv-shortlist-state-epoch st) 1))
  (set! (emmu-kv-shortlist-state-spine-len st) 0)
  (set! (emmu-kv-shortlist-state-mtp-kv-pos st) 0)
  (set! (emmu-kv-shortlist-state-saved-spine st) 0)
  (set! (emmu-kv-shortlist-state-prefix-hot-len st) 0)
  (set! (emmu-kv-shortlist-state-ast-ids-len st) 0)
  (set! (emmu-kv-shortlist-state-packed-len st) 0)
  st)

(def (emmu-shortlist-set-static-core! (st : emmu-kv-shortlist-state) tokens)
  (let* ((v (emmu-kv-shortlist-state-vocab-size st))
         (c (emmu-kv-shortlist-state-cap st))
         (lst (cond ((u32vector? tokens) (u32vector->list tokens))
                    ((s32vector? tokens) (s32vector->list tokens))
                    ((list? tokens) tokens)
                    (else '())))
         (valid (filter (lambda (t) (and (fixnum? t) (fx>= t 0) (fx< t v))) lst))
         (n (fxmin c (length valid)))
         (out (make-u32vector n 0)))
    (let lp ((i 0) (xs valid))
      (when (and (fx< i n) (pair? xs))
        (u32vector-set! out i (car xs))
        (lp (fx+ i 1) (cdr xs))))
    (set! (emmu-kv-shortlist-state-static-core st) out)
    n))

;; -------------------------------------------------------------------------
;; Model-Blind Frequency-Ranked Multilingual `static-core` Builder (ADR-0160)
;; -------------------------------------------------------------------------
;; Classifies a token piece directly from its raw decoded UTF-8 bytes with
;; ZERO external files and ZERO hardcoded model IDs:
;;   'unused | 'byte | 'cjk | 'ascii | 'other
(def (%buf-starts-with-unused? (buf : :u8vector) (len : :fixnum)) => :boolean
  (and (fx>= len 8)
       (fx= (u8vector-ref buf 0) 60)
       (fx= (u8vector-ref buf 1) 117)
       (fx= (u8vector-ref buf 2) 110)
       (fx= (u8vector-ref buf 3) 117)
       (fx= (u8vector-ref buf 4) 115)
       (fx= (u8vector-ref buf 5) 101)
       (fx= (u8vector-ref buf 6) 100)))

(def (emmu-shortlist-classify-utf8-bytes (buf : :u8vector) (len : :fixnum)) => :symbol
  (cond
    ((fx<= len 0) 'unused)
    ((%buf-starts-with-unused? buf len) 'unused)
    ((fx= len 1) 'byte)
    (else
     (let lp ((i 0) (all-ascii? #t))
       (if (fx>= i len)
         (if all-ascii? 'ascii 'other)
         (let ((b0 (u8vector-ref buf i)))
           (cond
             ((fx< b0 #x80) (lp (fx+ i 1) all-ascii?))
             ((and (fx<= (fx+ i 2) (fx- len 1))
                   (let ((b1 (u8vector-ref buf (fx+ i 1)))
                         (b2 (u8vector-ref buf (fx+ i 2))))
                     (and (fx= (fxand b1 #xC0) #x80)
                          (fx= (fxand b2 #xC0) #x80)
                          (or (and (fx>= b0 #xE4) (fx<= b0 #xE9))
                              (and (fx= b0 #xE3) (or (fx= b1 #x80) (fx>= b1 #x90)))
                              (and (fx= b0 #xEF) (fx>= b1 #xBC) (fx<= b1 #xBF))))))
              'cjk)
             (else (lp (fx+ i 1) #f)))))))))

;; Scan vocab `0 .. vocab-size - 1` ONCE in ascending BPE-rank order via a
;; backend-neutral `(decode-tok-fn tid out-u8) -> byte-len` callback, selecting
;; up to `cap` disjoint IDs across: raw bytes, lowest-ID ASCII/code, lowest-ID
;; CJK, and lowest-ID non-unused backfill. Early-exits when quotas are full!
(def (emmu-shortlist-build-ranked-core (vocab-size : :fixnum)
                                       (cap : :fixnum)
                                       decode-tok-fn
                                       (cjk-ratio : :real := 0.58)
                                       (ascii-ratio : :real := 0.28)
                                       (pinned-ids '()))
  => :u32vector
  (let* ((v     (fxmax 0 vocab-size))
         (lim   (fxmin v (fxmax 0 cap)))
         (seen  (make-hash-table-eq))
         (pin-l (let lp ((xs pinned-ids) (acc '()))
                  (if (or (null? xs) (fx>= (length acc) lim))
                    (reverse acc)
                    (let ((t (car xs)))
                      (if (and (fixnum? t) (fx>= t 0) (fx< t v) (not (hash-get seen t)))
                        (begin (hash-put! seen t #t) (lp (cdr xs) (cons t acc)))
                        (lp (cdr xs) acc))))))
         (np    (length pin-l))
         (rem   (fxmax 0 (fx- lim np)))
         (q-cjk  (fxmin rem (fxmax 0 (inexact->exact (floor (* rem (exact->inexact cjk-ratio)))))))
         ;; SB-32a: Reserve 60% of the CJK quota for single-character 3-byte CJK ideographs
         ;; scanned across the ENTIRE `0..V-1` vocabulary (capturing Gemma-4's `237,000+`
         ;; common single Hanzi before multi-character compounds!).
         (q-cjk1 (if (fx> q-cjk 0) (fxmax 1 (fxmin q-cjk (fxquotient (fx* q-cjk 60) 100))) 0))
         (q-cjkN (fxmax 0 (fx- q-cjk q-cjk1)))
         (q-asc  (fxmin (fx- rem q-cjk)
                        (fxmax 0 (inexact->exact (floor (* rem (exact->inexact ascii-ratio)))))))
         (q-byt  (fxmin 640 (fxmax 0 (fx- rem (fx+ q-cjk q-asc)))))
         (bytes-v (make-u32vector (fxmax 1 q-byt) 0))
         (asc-v   (make-u32vector (fxmax 1 q-asc) 0))
         (cjk1-v  (make-u32vector (fxmax 1 q-cjk1) 0))
         (cjkN-v  (make-u32vector (fxmax 1 q-cjkN) 0))
         (extra-v (make-u32vector (fxmax 1 rem) 0))
         (nb 0) (na 0) (nc1 0) (ncN 0) (ne 0)
         (tmp (make-u8vector 256 0)))
    (let lp ((tid 0))
      (when (and (fx< tid v)
                 (not (and (fx>= nb q-byt)
                           (fx>= na q-asc)
                           (fx>= nc1 q-cjk1)
                           (fx>= ncN q-cjkN)
                           (fx>= (fx+ nb (fx+ na (fx+ nc1 (fx+ ncN ne)))) rem))))
        (unless (hash-get seen tid)
          (let* ((blen-raw (decode-tok-fn tid tmp))
                 (blen (if (fixnum? blen-raw) blen-raw 0))
                 (cls  (emmu-shortlist-classify-utf8-bytes tmp blen)))
            (cond
              ((and (eq? cls 'byte) (fx< nb q-byt))
               (u32vector-set! bytes-v nb tid) (set! nb (fx+ nb 1)))
              ((and (eq? cls 'cjk) (fx= blen 3) (fx< nc1 q-cjk1))
               (u32vector-set! cjk1-v nc1 tid) (set! nc1 (fx+ nc1 1)))
              ((and (eq? cls 'cjk) (fx< ncN q-cjkN))
               (u32vector-set! cjkN-v ncN tid) (set! ncN (fx+ ncN 1)))
              ((and (eq? cls 'ascii) (fx< na q-asc))
               (u32vector-set! asc-v na tid) (set! na (fx+ na 1)))
              ((and (not (eq? cls 'unused)) (fx< ne rem))
               (u32vector-set! extra-v ne tid) (set! ne (fx+ ne 1))))))
        (lp (fx+ tid 1))))
    (let* ((base-n (fx+ np (fx+ nb (fx+ na (fx+ nc1 ncN)))))
           (fill-n (fxmin ne (fxmax 0 (fx- lim base-n))))
           (out-n  (fx+ base-n fill-n))
           (out    (make-u32vector out-n 0))
           (k 0))
      (for-each (lambda (t) (u32vector-set! out k t) (set! k (fx+ k 1))) pin-l)
      (do ((i 0 (fx+ i 1))) ((fx= i nb))
        (u32vector-set! out k (u32vector-ref bytes-v i)) (set! k (fx+ k 1)))
      (do ((i 0 (fx+ i 1))) ((fx= i nc1))
        (u32vector-set! out k (u32vector-ref cjk1-v i)) (set! k (fx+ k 1)))
      (do ((i 0 (fx+ i 1))) ((fx= i na))
        (u32vector-set! out k (u32vector-ref asc-v i)) (set! k (fx+ k 1)))
      (do ((i 0 (fx+ i 1))) ((fx= i ncN))
        (u32vector-set! out k (u32vector-ref cjkN-v i)) (set! k (fx+ k 1)))
      (do ((i 0 (fx+ i 1))) ((fx= i fill-n))
        (u32vector-set! out k (u32vector-ref extra-v i)) (set! k (fx+ k 1)))
      out)))

(def (emmu-shortlist-seed-ranked-core! (st : emmu-kv-shortlist-state)
                                       decode-tok-fn
                                       (cjk-ratio : :real := 0.58)
                                       (ascii-ratio : :real := 0.28)
                                       (pinned-ids '()))
  => :fixnum
  (let ((core (emmu-shortlist-build-ranked-core
                (emmu-kv-shortlist-state-vocab-size st)
                (emmu-kv-shortlist-state-cap st)
                decode-tok-fn cjk-ratio ascii-ratio pinned-ids)))
    (emmu-shortlist-set-static-core! st core)))

(def (%append-bounded-u32! dst cur-len cap vocab tokens)
  (let ((n cur-len))
    (let ((add-one
            (lambda (t)
              (when (and (fx< n cap) (fixnum? t) (fx>= t 0) (fx< t vocab))
                (u32vector-set! dst n t)
                (set! n (fx+ n 1))))))
      (cond
        ((list? tokens) (for-each add-one tokens))
        ((s32vector? tokens)
         (do ((i 0 (fx+ i 1))) ((fx= i (s32vector-length tokens)))
           (add-one (s32vector-ref tokens i))))
        ((u32vector? tokens)
         (do ((i 0 (fx+ i 1))) ((fx= i (u32vector-length tokens)))
           (add-one (u32vector-ref tokens i))))))
    n))

(def (emmu-shortlist-record-prefix-tokens! (st : emmu-kv-shortlist-state) tokens)
  (let ((nl (%append-bounded-u32!
              (emmu-kv-shortlist-state-prefix-hot st)
              (emmu-kv-shortlist-state-prefix-hot-len st)
              (emmu-kv-shortlist-state-cap st)
              (emmu-kv-shortlist-state-vocab-size st)
              tokens)))
    (set! (emmu-kv-shortlist-state-prefix-hot-len st) nl)
    nl))

(def (emmu-shortlist-record-ast-tokens! (st : emmu-kv-shortlist-state) tokens)
  (let ((nl (%append-bounded-u32!
              (emmu-kv-shortlist-state-ast-ids st)
              (emmu-kv-shortlist-state-ast-ids-len st)
              (emmu-kv-shortlist-state-cap st)
              (emmu-kv-shortlist-state-vocab-size st)
              tokens)))
    (set! (emmu-kv-shortlist-state-ast-ids-len st) nl)
    nl))

;; Priority-ordered O(|S|) deterministic composition (Lean Theorems 4-8):
;;   1. `wave-proposals` (100% coverage guaranteed whenever |proposals| <= cap!)
;;   2. `engram-hints`   (optional CJK / code N-gram continuations)
;;   3. `ast-ids`        (gerbil-parser typed structural identifiers)
;;   4. `prefix-hot`     (EMMU-KV lineage prompt/turn tokens)
;;   5. `static-core`    (model core frequent tokens)
;; Returns active shortlist size `packed-len` (`<= cap <= vocab-size`).
(def (emmu-shortlist-compose! (st : emmu-kv-shortlist-state)
                              (wave-proposals '())
                              (engram-hints '()))
  => :fixnum
  (let* ((v      (emmu-kv-shortlist-state-vocab-size st))
         (cap    (emmu-kv-shortlist-state-cap st))
         (dst    (emmu-kv-shortlist-state-packed-ids st))
         (stamps (emmu-kv-shortlist-state-stamp-vec st))
         (gen    (%next-stamp! st))
         (cnt    0))
    (def (emit! t)
      (when (and (fx< cnt cap) (fixnum? t) (fx>= t 0) (fx< t v)
                 (not (fx= (u32vector-ref stamps t) gen)))
        (u32vector-set! stamps t gen)
        (u32vector-set! dst cnt t)
        (set! cnt (fx+ cnt 1))))
    (def (emit-seq! seq limit)
      (cond
        ((list? seq)
         (let lp ((xs seq) (k 0))
           (when (and (pair? xs) (fx< cnt cap) (or (not limit) (fx< k limit)))
             (emit! (car xs))
             (lp (cdr xs) (fx+ k 1)))))
        ((s32vector? seq)
         (let ((m (if limit (fxmin limit (s32vector-length seq)) (s32vector-length seq))))
           (do ((i 0 (fx+ i 1))) ((or (fx= i m) (fx= cnt cap)))
             (emit! (s32vector-ref seq i)))))
        ((u32vector? seq)
         (let ((m (if limit (fxmin limit (u32vector-length seq)) (u32vector-length seq))))
           (do ((i 0 (fx+ i 1))) ((or (fx= i m) (fx= cnt cap)))
             (emit! (u32vector-ref seq i)))))))
    (emit-seq! wave-proposals #f)
    (emit-seq! engram-hints #f)
    (emit-seq! (emmu-kv-shortlist-state-ast-ids st) (emmu-kv-shortlist-state-ast-ids-len st))
    (emit-seq! (emmu-kv-shortlist-state-prefix-hot st) (emmu-kv-shortlist-state-prefix-hot-len st))
    (emit-seq! (emmu-kv-shortlist-state-static-core st) #f)
    (set! (emmu-kv-shortlist-state-packed-len st) cnt)
    cnt))

(def (emmu-shortlist-contains? (st : emmu-kv-shortlist-state) (tok : :fixnum)) => :boolean
  (let ((g (emmu-kv-shortlist-state-stamp-gen st)))
    (and (fx> g 0)
         (fx>= tok 0)
         (fx< tok (emmu-kv-shortlist-state-vocab-size st))
         (fx= (u32vector-ref (emmu-kv-shortlist-state-stamp-vec st) tok) g))))

;; Flat GPU/NPU upload + row-norm footprint bytes (`packed-ids` uint32 + optional float32 norms).
(def (emmu-shortlist-footprint-bytes (st : emmu-kv-shortlist-state) (with-norms? : :boolean := #t))
  => :integer
  (+ (* (emmu-kv-shortlist-state-cap st) 4)
     (if with-norms? (* (emmu-kv-shortlist-state-vocab-size st) 4) 0)))

(def (emmu-shortlist-fits-profile? (st : emmu-kv-shortlist-state) profile) => :boolean
  (let* ((bytes (emmu-shortlist-footprint-bytes st #t))
         (mb    (/ (exact->inexact bytes) (* 1024.0 1024.0))))
    (<= mb (exact->inexact (.@ profile fast-cache-mib)))))

;; -------------------------------------------------------------------------
;; Drafter / MTP Prompt KV Lineage Sync (Lean Theorems 9-11)
;; -------------------------------------------------------------------------

(def (emmu-mtp-lineage-prefill! (st : emmu-kv-shortlist-state)
                                (prompt-len : :fixnum)
                                (prompt-tokens '())
                                (tree-st #f)
                                (mtp-set-pos-fn #f))
  => :boolean
  (if (or (fx< prompt-len 0) (fx> prompt-len (emmu-kv-shortlist-state-max-seq st)))
    #f
    (begin
      (set! (emmu-kv-shortlist-state-epoch st) (fx+ (emmu-kv-shortlist-state-epoch st) 1))
      (set! (emmu-kv-shortlist-state-spine-len st) prompt-len)
      (set! (emmu-kv-shortlist-state-mtp-kv-pos st) prompt-len)
      (set! (emmu-kv-shortlist-state-saved-spine st) prompt-len)
      (set! (emmu-kv-shortlist-state-prefix-hot-len st) 0)
      (when (not (null? prompt-tokens))
        (emmu-shortlist-record-prefix-tokens! st prompt-tokens))
      (when (emmu-kv-tree-state? tree-st)
        (set! (emmu-kv-tree-state-spine-len tree-st) prompt-len))
      (when mtp-set-pos-fn (mtp-set-pos-fn prompt-len))
      #t)))

(def (emmu-mtp-lineage-commit! (st : emmu-kv-shortlist-state)
                               (n-acc : :fixnum)
                               (accepted-tokens '())
                               (tree-st #f)
                               (mtp-set-pos-fn #f))
  => :boolean
  (let ((next-pos (fx+ (emmu-kv-shortlist-state-spine-len st) n-acc)))
    (if (or (fx< n-acc 0) (fx> next-pos (emmu-kv-shortlist-state-max-seq st)))
      #f
      (begin
        (set! (emmu-kv-shortlist-state-saved-spine st) (emmu-kv-shortlist-state-spine-len st))
        (set! (emmu-kv-shortlist-state-epoch st) (fx+ (emmu-kv-shortlist-state-epoch st) 1))
        (set! (emmu-kv-shortlist-state-spine-len st) next-pos)
        (set! (emmu-kv-shortlist-state-mtp-kv-pos st) next-pos)
        (when (not (null? accepted-tokens))
          (emmu-shortlist-record-prefix-tokens! st accepted-tokens))
        (when (emmu-kv-tree-state? tree-st)
          (set! (emmu-kv-tree-state-spine-len tree-st) next-pos))
        (when mtp-set-pos-fn (mtp-set-pos-fn next-pos))
        #t))))

(def (emmu-mtp-lineage-rollback! (st : emmu-kv-shortlist-state)
                                 (saved-pos : :fixnum := -1)
                                 (tree-st #f)
                                 (mtp-set-pos-fn #f))
  => :boolean
  (let ((target (if (fx>= saved-pos 0) saved-pos (emmu-kv-shortlist-state-saved-spine st))))
    (if (or (fx< target 0) (fx> target (emmu-kv-shortlist-state-spine-len st)))
      #f
      (begin
        (set! (emmu-kv-shortlist-state-epoch st) (fx+ (emmu-kv-shortlist-state-epoch st) 1))
        (set! (emmu-kv-shortlist-state-spine-len st) target)
        (set! (emmu-kv-shortlist-state-mtp-kv-pos st) target)
        (when (emmu-kv-tree-state? tree-st)
          (set! (emmu-kv-tree-state-spine-len tree-st) target))
        (when mtp-set-pos-fn (mtp-set-pos-fn target))
        #t))))

(def (emmu-mtp-lineage-in-sync? (st : emmu-kv-shortlist-state) (tree-st #f)) => :boolean
  (and (fx= (emmu-kv-shortlist-state-mtp-kv-pos st) (emmu-kv-shortlist-state-spine-len st))
       (fx<= (emmu-kv-shortlist-state-spine-len st) (emmu-kv-shortlist-state-max-seq st))
       (or (not (emmu-kv-tree-state? tree-st))
           (fx= (emmu-kv-tree-state-spine-len tree-st) (emmu-kv-shortlist-state-spine-len st)))))

;; -------------------------------------------------------------------------
;; Mathematically Exact Target Certificates (Fail-Closed, Lean Thms 12-20)
;; -------------------------------------------------------------------------

;; Greedy 0-ULP certificate: skip full LM-Head iff `ub-tail <= best-shortlist-logit`
;; (strict `<` when `strict-no-tie?` guarantees canonical tie-break invariance).
(def (emmu-shortlist-certify-greedy (best-logit : :real)
                                    (ub-tail : :real)
                                    (strict-no-tie? : :boolean := #t)
                                    (st #f))
  => :symbol
  (let ((ok? (and (finite? best-logit)
                  (finite? ub-tail)
                  (if strict-no-tie? (< ub-tail best-logit) (<= ub-tail best-logit)))))
    (when (emmu-kv-shortlist-state? st)
      (if ok?
        (set! (emmu-kv-shortlist-state-cert-hits st)
              (fx+ (emmu-kv-shortlist-state-cert-hits st) 1))
        (set! (emmu-kv-shortlist-state-cert-fallbacks st)
              (fx+ (emmu-kv-shortlist-state-cert-fallbacks st) 1))))
    (if ok? 'cert-hit 'fallback-full)))

;; Stochastic `temp > 0` Leviathan-Chen tri-state exact interval certificate (0-KL):
;; Given uniform draw `u` in [0,1), draft prob `q > 0`, unnormalized target weight
;; `w = exp(logit_x / T) > 0`, exact shortlist normalizer `z-s > 0`, and upper bound
;; `u-tail >= 0` on `Z_{V \ S}`:
;;   - `u * q * (z-s + u-tail) <= w` -> 'cert-accept  (100% exact 0-KL ACCEPT!)
;;   - `w < u * q * z-s`             -> 'cert-reject  (100% exact 0-KL REJECT!)
;;   - otherwise                     -> 'fallback-full (fail-closed!)
(def (emmu-shortlist-certify-stochastic-interval (u : :real)
                                                 (q : :real)
                                                 (w : :real)
                                                 (z-s : :real)
                                                 (u-tail : :real)
                                                 (st #f))
  => :symbol
  (let ((verdict
          (cond
            ((or (not (finite? u)) (not (finite? q)) (not (finite? w))
                 (not (finite? z-s)) (not (finite? u-tail))
                 (<= q 0.0) (<= z-s 0.0) (< u 0.0) (< w 0.0) (< u-tail 0.0))
             'fallback-full)
            ((<= (* u q (+ z-s u-tail)) w) 'cert-accept)
            ((< w (* u q z-s)) 'cert-reject)
            (else 'fallback-full))))
    (when (emmu-kv-shortlist-state? st)
      (if (eq? verdict 'cert-accept)
        (set! (emmu-kv-shortlist-state-cert-hits st)
              (fx+ (emmu-kv-shortlist-state-cert-hits st) 1))
        (set! (emmu-kv-shortlist-state-cert-fallbacks st)
              (fx+ (emmu-kv-shortlist-state-cert-fallbacks st) 1))))
    verdict))

;; Sound Cauchy-Schwarz / orthogonal-residual upper bound across out-of-shortlist rows:
;; `max_{j ∉ S} (proj-dots[j] + res-norms[j] * h-perp-norm)`.
(def (emmu-shortlist-tail-ub-from-norms (st : emmu-kv-shortlist-state)
                                        (res-norms : :f32vector)
                                        (h-perp-norm : :real)
                                        (proj-dots #f))
  => :flonum
  (let* ((v (fxmin (emmu-kv-shortlist-state-vocab-size st) (f32vector-length res-norms)))
         (stamps (emmu-kv-shortlist-state-stamp-vec st))
         (gen (emmu-kv-shortlist-state-stamp-gen st))
         (hn (exact->inexact (max 0.0 h-perp-norm)))
         (ub -1e30))
    (do ((j 0 (fx+ j 1))) ((fx= j v) ub)
      (when (or (fx= gen 0) (not (fx= (u32vector-ref stamps j) gen)))
        (let* ((base (if proj-dots (f32vector-ref proj-dots j) 0.0))
               (cand (+ base (* (f32vector-ref res-norms j) hn))))
          (when (> cand ub) (set! ub cand)))))))

;; -------------------------------------------------------------------------
;; Genuine POO Prototype Hierarchy (`.def` + `.+`)
;; -------------------------------------------------------------------------

(.def (EmmuVocabShortlist. self [EmmuShortlistPolicyJson])
  .make-state:
   (lambda (vocab-size (max-seq 2048) (cap #f))
     (validate EmmuShortlistPolicyContract self)
     (make-emmu-kv-shortlist vocab-size max-seq (or cap (.@ self max-cap))))

  .compose!:
   (lambda (st proposals (engram-hints '()))
     (emmu-shortlist-compose! st proposals engram-hints))

  .prefill-sync!:
   (lambda (st prompt-len prompt-tokens (tree-st #f) (mtp-set-pos-fn #f))
     (emmu-mtp-lineage-prefill! st prompt-len prompt-tokens tree-st mtp-set-pos-fn))

  .commit-sync!:
   (lambda (st n-acc accepted-tokens (tree-st #f) (mtp-set-pos-fn #f))
     (emmu-mtp-lineage-commit! st n-acc accepted-tokens tree-st mtp-set-pos-fn))

  .rollback-sync!:
   (lambda (st (saved-pos -1) (tree-st #f) (mtp-set-pos-fn #f))
     (emmu-mtp-lineage-rollback! st saved-pos tree-st mtp-set-pos-fn))

  .certify-greedy:
   (lambda (st best-logit ub-tail)
     (if (.@ self enable-target-greedy-cert)
       (emmu-shortlist-certify-greedy best-logit ub-tail #t st)
       'fallback-full))

  .certify-stochastic:
   (lambda (st u q w z-s u-tail)
     (if (.@ self enable-target-stochastic-cert)
       (emmu-shortlist-certify-stochastic-interval u q w z-s u-tail st)
       'fallback-full)))

;; Unconditional exact draft-only mask (e.g. Qwen4 blk.40 MTP 30.3x LM-Head reduction).
(.def (EmmuDraftOnlyShortlist. @ [EmmuVocabShortlist.])
  name: "emmu-draft-only-shortlist"
  enable-draft-mask: #t
  enable-target-greedy-cert: #f
  enable-target-stochastic-cert: #f)

;; Full draft + fail-closed certified target shortlist.
(.def (EmmuStrictCertifiedShortlist. @ [EmmuVocabShortlist.])
  name: "emmu-strict-certified-shortlist"
  enable-draft-mask: #t
  enable-target-greedy-cert: #t
  enable-target-stochastic-cert: #t
  require-strict-fallback: #t)

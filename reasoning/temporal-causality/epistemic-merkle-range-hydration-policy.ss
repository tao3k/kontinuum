;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy
;;;
;;; Constitutional Law 30 — Merkle-Authenticated `O(|M-Cone| log V)` Byte-Range
;;; `KONTGAR1` Cold Hydration & Direct Structured Focal-Cut Closure Policy.
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4 (`-DwarningAsError=true`, `0 sorry`, `0 axiom`):
;;;     `dev/proofs/lean/InferenceContextSystem/MerkleRangeColdHydrationAndDirectCutSafety.lean`
;;;     (Theorems `MK-1a..1d`, `MK-2a..2b`, `MK-3a`, `MK-4a`, `[RED-NEG-MK-1..7]`).
;;;   - Two-Layer `LeanPoo.Quint` (`43/43`, `0`-byte drift, `9/9` incl. `7/7` delta mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsMerkleRangeColdHydrationSpec.lean`.
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`, `0` I/O, `0` FFI).

(import (only-in :clan/poo/object .def .@ .ref)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :std/string/misc string-trim string-join)
        "./epistemic-mvcc-sexpr-interlock.ss"
        "./epistemic-micro-graphar.ss")

(export
  +KONTMRK-MAGIC+
  +KONTMRK-VERSION+
  +KONTMRK-HEADER-BYTES+
  +KONTMRK-DIGEST-BYTES+
  +KONTMRK-LEAF-DOMAIN-TAG+
  +KONTMRK-INTERNAL-DOMAIN-TAG+
  +KONTMRK-PAD-LEAF-PREIMAGE+
  (struct-out merkle-header-info)
  (struct-out merkle-cut-node-meta)
  (struct-out merkle-range-hydration-verdict)
  MerkleColdRangePolicy.
  DirectStructuredCutPolicy.
  merkle-tree-leaf-cap
  merkle-tree-depth
  merkle-tree-total-nodes
  merkle-tree-file-bytes
  merkle-tree-node-byte-offset
  merkle-auth-path-steps
  merkle-leaf-preimage-u8
  merkle-internal-preimage-u8
  merkle-header-encode-u8
  merkle-header-decode
  merkle-range-io-upper-bound
  merkle-range-evaluate-hydration
  direct-cut-strip-emmu-meta-lines
  direct-cut-build-epistemic-org-graph)

;; ============================================================================
;; 1. `KONTMRK1` Binary Merkle Tree Constants & Exact Geometry (`MK-1a`/`MK-1b`)
;; ============================================================================

(def +KONTMRK-MAGIC+               "KONTMRK1")
(def +KONTMRK-VERSION+             1)
(def +KONTMRK-HEADER-BYTES+        56) ;; 8B magic + 4*4B u32 (ver,vc,cap,depth) + 32B root
(def +KONTMRK-DIGEST-BYTES+        32)
(def +KONTMRK-LEAF-DOMAIN-TAG+     0)  ;; RFC-6962 style 0x00 leaf separation
(def +KONTMRK-INTERNAL-DOMAIN-TAG+ 1)  ;; RFC-6962 style 0x01 internal separation
(def +KONTMRK-PAD-LEAF-PREIMAGE+
  (let* ((s (string->bytes "KONTMRK1-PAD"))
         (n (u8vector-length s))
         (u (make-u8vector (fx+ 1 n) 0)))
    (u8vector-set! u 0 +KONTMRK-LEAF-DOMAIN-TAG+)
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      (u8vector-set! u (fx+ 1 i) (u8vector-ref s i)))))

(defstruct merkle-header-info
  ((version      : :fixnum)
   (vertex-count : :fixnum)
   (leaf-cap     : :fixnum)
   (depth        : :fixnum)
   (root-u8      : :u8vector))
  transparent: #t
  final: #t)

(defstruct merkle-cut-node-meta
  ((entity-id     : :string)
   (stratum       : :fixnum)
   (c4-rank       : :fixnum)
   (authority     : :fixnum)
   (vt-start      : :fixnum)
   (vt-end        : :fixnum)
   (kt            : :fixnum)
   (flags         : :fixnum)
   (domain-id     : :string)
   (generation-id : :fixnum))
  transparent: #t
  final: #t)

(defstruct merkle-range-hydration-verdict
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (full-cold-file-reads    : :fixnum)
   (cold-disk-bytes-read    : :fixnum)
   (merkle-proof-bytes-read : :fixnum)
   (cold-total-file-bytes   : :fixnum)
   (cold-io-skip-pct        : :flonum)
   (merkle-proofs-verified  : :fixnum)
   (defeated-bytes-read     : :fixnum)
   (eager-org-reparses      : :fixnum)
   (leaked-device-handles   : :fixnum)
   (traced-policy-slots     : :list))
  transparent: #t
  final: #t)

(def (%put-u32-le! (buf : :u8vector) (pos : :fixnum) (val : :fixnum)) => :void
  (u8vector-set! buf pos         (bitwise-and val #xff))
  (u8vector-set! buf (fx+ pos 1) (bitwise-and (arithmetic-shift val -8) #xff))
  (u8vector-set! buf (fx+ pos 2) (bitwise-and (arithmetic-shift val -16) #xff))
  (u8vector-set! buf (fx+ pos 3) (bitwise-and (arithmetic-shift val -24) #xff))
  (void))

(def (%get-u32-le (buf : :u8vector) (pos : :fixnum)) => :fixnum
  (bitwise-ior
    (u8vector-ref buf pos)
    (arithmetic-shift (u8vector-ref buf (fx+ pos 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ pos 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ pos 3)) 24)))

;; Smallest power of two `M >= max(1, vc)`.
(def (merkle-tree-leaf-cap (vc : :fixnum)) => :fixnum
  (let ((target (fxmax 1 vc)))
    (let lp ((cap 1))
      (if (fx>= cap target) cap (lp (fx* cap 2))))))

;; Exact tree depth `D = log2(leaf-cap)`.
(def (merkle-tree-depth (leaf-cap : :fixnum)) => :fixnum
  (let lp ((c (fxmax 1 leaf-cap)) (d 0))
    (if (fx<= c 1) d (lp (fxquotient c 2) (fx+ d 1)))))

;; Total stored 1-indexed nodes `tree[1 .. 2*M - 1]`.
(def (merkle-tree-total-nodes (leaf-cap : :fixnum)) => :fixnum
  (fx- (fx* 2 (fxmax 1 leaf-cap)) 1))

;; Exact binary file size of `cold_merkle/chunk0.kgar`.
(def (merkle-tree-file-bytes (leaf-cap : :fixnum)) => :fixnum
  (fx+ +KONTMRK-HEADER-BYTES+
       (fx* (merkle-tree-total-nodes leaf-cap) +KONTMRK-DIGEST-BYTES+)))

;; Byte offset of 1-indexed tree node `k` (`1 <= k <= 2*M - 1`) inside `cold_merkle/chunk0.kgar`.
(def (merkle-tree-node-byte-offset (node-idx : :fixnum)) => :fixnum
  (fx+ +KONTMRK-HEADER-BYTES+ (fx* (fx- node-idx 1) +KONTMRK-DIGEST-BYTES+)))

;; Compute bottom-up authentication path steps for leaf `vid` (`0 <= vid < leaf-cap`).
;; Returns list of `(cons sibling-node-idx sibling-is-right?)` from leaf up to root's child.
(def (merkle-auth-path-steps (vid : :fixnum) (leaf-cap : :fixnum)) => :list
  (let lp ((cur (fx+ leaf-cap vid)) (acc '()))
    (if (fx<= cur 1)
      (reverse acc)
      (let* ((even?   (fx= (bitwise-and cur 1) 0))
             (sib-idx (if even? (fx+ cur 1) (fx- cur 1))))
        (lp (fxquotient cur 2) (cons (cons sib-idx even?) acc))))))

;; Domain-separated leaf preimage (`Theorem MK-1a`):
;;   `0x00 || u32_le(vid) || u32_le(cold_off) || u32_le(cold_len) || raw_slice_u8`
;; Cryptographically binds vertex ID, byte offset, byte length, and exact payload bytes!
(def (merkle-leaf-preimage-u8
       (vid : :fixnum) (cold-off : :fixnum) (cold-len : :fixnum)
       (slice-u8 : :u8vector)) => :u8vector
  (let* ((slen (u8vector-length slice-u8))
         (out  (make-u8vector (fx+ 13 slen) 0)))
    (u8vector-set! out 0 +KONTMRK-LEAF-DOMAIN-TAG+)
    (%put-u32-le! out 1 vid)
    (%put-u32-le! out 5 cold-off)
    (%put-u32-le! out 9 cold-len)
    (subu8vector-move! slice-u8 0 slen out 13)
    out))

;; Domain-separated internal node preimage (`Theorem MK-1a`):
;;   `0x01 || left_32B || right_32B` (65 bytes).
(def (merkle-internal-preimage-u8
       (left-u8 : :u8vector) (right-u8 : :u8vector)) => :u8vector
  (let ((out (make-u8vector (fx+ 1 (fx* 2 +KONTMRK-DIGEST-BYTES+)) 0)))
    (u8vector-set! out 0 +KONTMRK-INTERNAL-DOMAIN-TAG+)
    (subu8vector-move! left-u8  0 +KONTMRK-DIGEST-BYTES+ out 1)
    (subu8vector-move! right-u8 0 +KONTMRK-DIGEST-BYTES+ out (fx+ 1 +KONTMRK-DIGEST-BYTES+))
    out))

;; Encode 56-byte `KONTMRK1` binary header.
(def (merkle-header-encode-u8
       (vc : :fixnum) (leaf-cap : :fixnum) (depth : :fixnum) (root-u8 : :u8vector))
  => :u8vector
  (let* ((buf (make-u8vector +KONTMRK-HEADER-BYTES+ 0))
         (mb  (string->bytes +KONTMRK-MAGIC+)))
    (subu8vector-move! mb 0 8 buf 0)
    (%put-u32-le! buf 8 +KONTMRK-VERSION+)
    (%put-u32-le! buf 12 vc)
    (%put-u32-le! buf 16 leaf-cap)
    (%put-u32-le! buf 20 depth)
    (subu8vector-move! root-u8 0 +KONTMRK-DIGEST-BYTES+ buf 24)
    buf))

;; Fail-closed 56-byte `KONTMRK1` header decoder; returns `merkle-header-info` or `#f`.
(def (merkle-header-decode (hdr-u8 : :u8vector))
  (if (not (and (u8vector? hdr-u8) (fx>= (u8vector-length hdr-u8) +KONTMRK-HEADER-BYTES+)))
    #f
    (let ((mb (string->bytes +KONTMRK-MAGIC+)))
      (if (not (let lp ((i 0))
                 (or (fx>= i 8)
                     (and (fx= (u8vector-ref hdr-u8 i) (u8vector-ref mb i))
                          (lp (fx+ i 1))))))
        #f
        (let* ((ver   (%get-u32-le hdr-u8 8))
               (vc    (%get-u32-le hdr-u8 12))
               (cap   (%get-u32-le hdr-u8 16))
               (depth (%get-u32-le hdr-u8 20))
               (exp-c (merkle-tree-leaf-cap vc))
               (exp-d (merkle-tree-depth exp-c)))
          (if (not (and (fx= ver +KONTMRK-VERSION+)
                        (fx>= vc 0)
                        (fx= cap exp-c)
                        (fx= depth exp-d)))
            #f
            (let ((root (make-u8vector +KONTMRK-DIGEST-BYTES+ 0)))
              (subu8vector-move! hdr-u8 24 +KONTMRK-HEADER-BYTES+ root 0)
              (make-merkle-header-info ver vc cap depth root))))))))

;; Exact algebraic byte-I/O upper bound (`Theorem MK-1b`), independent of total archive bytes.
(def (merkle-range-io-upper-bound
       (cut-count : :fixnum) (max-slice-bytes : :fixnum) (tree-depth : :fixnum)) => :fixnum
  (fx+ 24
       (fx* cut-count (fx+ 8 max-slice-bytes))
       +KONTMRK-HEADER-BYTES+
       (fx* cut-count (fx* +KONTMRK-DIGEST-BYTES+ tree-depth))))

;; ============================================================================
;; 2. Pure POO Policy Prototypes & CLOS-MOP Verification Gate (`MK-1..MK-4`)
;; ============================================================================

(.def MerkleColdRangePolicy.
  feature-name:                  'law30-merkle-authenticated-range-cold-hydration
  implementation-name:           'kontmrk1-domain-separated-merkle-range-policy
  require-zero-full-cold-reads?: #t
  require-anchor-verified?:      #t
  require-all-merkle-proofs-ok?: #t
  require-zero-defeated-reads?:  #t
  require-zero-eager-reparses?:  #t
  require-zero-leaked-handles?:  #t
  max-hot-cache-entries:         16)

(.def DirectStructuredCutPolicy.
  feature-name:                     'law30-direct-structured-cut-and-deferred-org-ssot
  implementation-name:              'zero-roundtrip-kontgar-to-epistemic-graph-policy
  strip-emmu-meta-from-raw-text?:   #t
  defer-org-ssot-materialization?:  #t
  preserve-lossless-orgize-export?: #t)

(.defgeneric merkle-range-evaluate-hydration
  (policy anchor-verified? all-proofs-ok? full-cold-reads
   cold-disk-bytes proof-bytes total-cold-bytes
   proofs-verified defeated-bytes-read
   eager-org-reparses leaked-handles))

(.defmethod (merkle-range-evaluate-hydration
              (policy (prototype MerkleColdRangePolicy.))
              anchor-verified?
              all-proofs-ok?
              full-cold-reads
              cold-disk-bytes
              proof-bytes
              total-cold-bytes
              proofs-verified
              defeated-bytes-read
              eager-org-reparses
              leaked-handles)
  (let-values (((res traced)
                (trace-slot-dependencies
                  (lambda ()
                    (let* ((req-zero-full (.ref policy 'require-zero-full-cold-reads?))
                           (req-anchor    (.ref policy 'require-anchor-verified?))
                           (req-proofs    (.ref policy 'require-all-merkle-proofs-ok?))
                           (req-zero-def  (.ref policy 'require-zero-defeated-reads?))
                           (req-zero-rep  (.ref policy 'require-zero-eager-reparses?))
                           (req-zero-leak (.ref policy 'require-zero-leaked-handles?))
                           (tot-io        (fx+ cold-disk-bytes proof-bytes))
                           (skip-pct      (if (fx> total-cold-bytes 0)
                                            (flmax 0.0
                                              (fl* 100.0
                                                   (fl- 1.0 (fl/ (exact->inexact tot-io)
                                                                 (exact->inexact total-cold-bytes)))))
                                            0.0)))
                      (cond
                        ((and req-anchor (not anchor-verified?))
                         (cons #f 'merkle-anchor-unverified))
                        ((and req-proofs (not all-proofs-ok?))
                         (cons #f 'merkle-proof-mismatch))
                        ((and req-zero-full (fx> full-cold-reads 0))
                         (cons #f 'full-cold-file-read-violation))
                        ((and req-zero-def (fx> defeated-bytes-read 0))
                         (cons #f 'defeated-zombie-range-read-violation))
                        ((and req-zero-rep (fx> eager-org-reparses 0))
                         (cons #f 'eager-org-reparse-violation))
                        ((and req-zero-leak (fx> leaked-handles 0))
                         (cons #f 'block-device-handle-leak-violation))
                        (else
                         (cons #t (cons 'merkle-range-direct-admitted skip-pct)))))))))
    (let* ((ok?    (car res))
           (reason (if ok? (cadr res) (cdr res)))
           (skip   (if ok? (cddr res) 0.0)))
      (make-merkle-range-hydration-verdict
        ok? reason full-cold-reads cold-disk-bytes proof-bytes
        total-cold-bytes skip proofs-verified defeated-bytes-read
        eager-org-reparses leaked-handles traced))))

;; ============================================================================
;; 3. Direct Structured Cut -> `epistemic-org-graph` Projection (`MK-2a`/`MK-2b`)
;; ============================================================================

(def (%str-prefix-ci? (s : :string) (pfx : :string)) => :boolean
  (let ((sl (string-length s)) (pl (string-length pfx)))
    (and (fx>= sl pl)
         (let lp ((i 0))
           (or (fx>= i pl)
               (and (char-ci=? (string-ref s i) (string-ref pfx i))
                    (lp (fx+ i 1))))))))

;; Strip `:EMUU_META_*:` property lines so metadata adds strictly `0` LLM tokens,
;; while preserving every verbatim content byte intact (`0` lossy summarization!).
(def (direct-cut-strip-emmu-meta-lines (raw : :string)) => :string
  (let ((len (string-length raw)))
    (if (fx= len 0)
      ""
      (let lp ((i 0) (s 0) (acc '()) (stripped? #f))
        (cond
          ((fx>= i len)
           (let ((line (substring raw s len)))
             (if (%str-prefix-ci? (string-trim line) ":EMUU_META_")
               (string-join (reverse acc) "\n")
               (if stripped?
                 (string-join (reverse (cons line acc)) "\n")
                 raw))))
          ((char=? (string-ref raw i) #\newline)
           (let ((line (substring raw s i)))
             (if (%str-prefix-ci? (string-trim line) ":EMUU_META_")
               (lp (fx+ i 1) (fx+ i 1) acc #t)
               (lp (fx+ i 1) (fx+ i 1) (cons line acc) stripped?))))
          (else (lp (fx+ i 1) s acc stripped?)))))))

(def (%extract-headline-title (raw : :string) (fallback : :string)) => :string
  (let* ((t (string-trim raw))
         (n (string-length t)))
    (if (or (fx<= n 2) (not (char=? (string-ref t 0) #\*)))
      fallback
      (let* ((eol (let lp ((i 0))
                    (cond ((fx>= i n) n)
                          ((char=? (string-ref t i) #\newline) i)
                          (else (lp (fx+ i 1))))))
             (line (string-trim (substring t 0 eol)))
             (after-stars
               (let lp ((i 0) (m (string-length line)))
                 (if (and (fx< i m) (char=? (string-ref line i) #\*))
                   (lp (fx+ i 1) m)
                   (string-trim (substring line i m))))))
        (if (fx> (string-length after-stars) 0) after-stars fallback)))))

(def (%authority->prio-str (auth : :fixnum)) => :string
  (cond ((fx>= auth 3) "A")
        ((fx= auth 2)  "B")
        ((fx= auth 1)  "C")
        (else          "D")))

(.defgeneric direct-cut-build-epistemic-org-graph
  (policy cells-alist meta-by-id edges domain-id))

;; Directly projects verified `KONTGAR1` cut `(cells-alist, meta-by-id, edges)` into
;; `(values epistemic-org-graph raw-text-by-id)` in `O(|M-Cone|)` with `0` Org reparses!
(.defmethod (direct-cut-build-epistemic-org-graph
              (policy (prototype DirectStructuredCutPolicy.))
              cells-alist
              meta-by-id
              edges
              domain-id)
  (let* ((strip?   (.ref policy 'strip-emmu-meta-from-raw-text?))
         (node-ht  (make-hash-table))
         (raw-ht   (make-hash-table))
         (nodes-rv '())
         (edges-rv '()))
    (for-each
      (lambda (kv)
        (let* ((eid  (car kv))
               (cell (:- (cdr kv) micro-graphar-cold-cell))
               (meta (and (hash-table? meta-by-id) (hash-get meta-by-id eid)))
               (str  (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-stratum (:- meta merkle-cut-node-meta))
                       1))
               (rk   (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-c4-rank (:- meta merkle-cut-node-meta))
                       str))
               (auth (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-authority (:- meta merkle-cut-node-meta))
                       2))
               (vts  (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-vt-start (:- meta merkle-cut-node-meta))
                       0))
               (vte  (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-vt-end (:- meta merkle-cut-node-meta))
                       999999999999))
               (kt   (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-kt (:- meta merkle-cut-node-meta))
                       0))
               (flgs (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-flags (:- meta merkle-cut-node-meta))
                       +GRAPHAR-FLAG-COMMITTED+))
               (dom  (let ((cd (micro-graphar-cold-cell-domain-id cell)))
                       (if (and (string? cd) (fx> (string-length cd) 0)) cd domain-id)))
               (gen  (if (merkle-cut-node-meta? meta)
                       (merkle-cut-node-meta-generation-id (:- meta merkle-cut-node-meta))
                       1))
               (raw0 (micro-graphar-cold-cell-verbatim-payload cell))
               (txt  (if strip? (direct-cut-strip-emmu-meta-lines raw0) raw0))
               (rawb (u8vector-length (string->bytes txt)))
               (tit  (%extract-headline-title txt (string-append "Sediment Fact " eid)))
               (l1b  (fxmin rawb (fx+ 24 (string-length eid) (string-length tit))))
               (mode (if (not (fx= (bitwise-and flgs +GRAPHAR-FLAG-DEFEATED+) 0))
                       +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+
                       +EPISTEMIC-MODE-COMMITTED+))
               (tags (list (string-append "tenant_" dom) "sediment_hydrated"))
               (props (list
                        (cons "ID" eid)
                        (cons "EMUU_STRATUM" (number->string str))
                        (cons "C4_RANK" (number->string rk))
                        (cons "TENANT_DOMAIN" dom)
                        (cons "VALID_FROM" (number->string vts))
                        (cons "VALID_TO" (number->string vte))
                        (cons "TX_TIME" (number->string kt))
                        (cons "ORG_TODO_KEYWORD" "ACTIVE")
                        (cons "ORG_PRIORITY" (%authority->prio-str auth))))
               (meta-al (list
                          (cons "EMUU_META_FACT_ID" (micro-graphar-cold-cell-fact-id cell))
                          (cons "EMUU_META_GENERATION_ID" (number->string gen))
                          (cons "EMUU_META_CONTENT_DIGEST"
                                (micro-graphar-cold-cell-raw-content-digest cell))))
               (node (make-epistemic-org-node
                       eid #f eid 1 str tit tags props meta-al
                       '() '() #f mode 0 vts vte kt auth dom rawb rawb l1b '())))
          (hash-put! node-ht eid node)
          (hash-put! raw-ht eid txt)
          (set! nodes-rv (cons node nodes-rv))))
      cells-alist)
    ;; Project all verified intra-cut CSR lateral edges without losing causal structure!
    (for-each
      (lambda (e)
        (when (micro-graphar-edge-record? e)
          (let* ((er  (:- e micro-graphar-edge-record))
                 (src (micro-graphar-edge-record-source-entity er))
                 (dst (micro-graphar-edge-record-dest-entity er)))
            (when (and (hash-key? node-ht src) (hash-key? node-ht dst))
              (let ((emode (if (eq? (micro-graphar-edge-record-validity er) 'defeated)
                             +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+
                             +EPISTEMIC-MODE-COMMITTED+)))
                (set! edges-rv
                  (cons (make-epistemic-lateral-edge
                          src dst
                          (micro-graphar-edge-record-rel-kind er)
                          emode 0
                          (micro-graphar-edge-record-vt-start er)
                          (micro-graphar-edge-record-vt-end er)
                          (micro-graphar-edge-record-kt er))
                        edges-rv)))))))
      edges)
    (values (make-epistemic-org-graph (reverse nodes-rv) (reverse edges-rv) node-ht)
            raw-ht)))

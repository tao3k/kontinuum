;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
;;;
;;; Pure algebraic gates & virtual-to-physical coordinate bijection for
;;; 1000M-scale `EMMU-KV` + `Org/GQL` multi-turn follow-up memory, model-blind
;;; chat-template framing, 5-axis cut isolation, and selective `DRed` branch
;;; cache preservation.
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/InferenceContextSystem/EmmuKv1000mFollowUpAndCausalCutSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsEmmuKv1000mFollowUpSpec.lean`
;;;
;;; Strictly pure `Std.Lease`: ZERO higher-layer imports, ZERO C/FFI, ZERO I/O.

(import (only-in :clan/poo/object .def))

(export
  +ef-default-max-episodic-turns+
  (struct-out ef-cut-cache-key)
  (struct-out ef-virtual-phys-span)
  ef-query-strip-bos-count
  ef-cut-cache-key-match?
  ef-pack-virtual-cut-spans
  ef-physical-spans-bounded?
  ef-live-append-admissible?
  ef-branch-intersects-blast?
  ef-sb-cache-runtime-bufs-match?
  ef-effective-layer-scan-bound
  EmmuKv1000mFollowUpClosure.)

(declare (block) (standard-bindings) (extended-bindings))

(def +ef-default-max-episodic-turns+ 8)

;; 5-axis active-cut & branch-cache isolation key:
;; `(cut-key, content-digest, corpus-epoch, tenant-tag, cert-digest)`.
(defstruct ef-cut-cache-key
  ((cut-key        : :integer)
   (content-digest : :integer)
   (corpus-epoch   : :fixnum)
   (tenant-tag     : :fixnum)
   (cert-digest    : :fixnum))
  transparent: #t
  final: #t)

;; One injective Virtual (`[0 .. 1000M+)`) -> Physical (`[0 .. max_phys_seq)`)
;; `EMMU-KV` page-table entry for a mounted Org causal-cut section.
(defstruct ef-virtual-phys-span
  ((section-id : :string)
   (v-start    : :integer)
   (v-len      : :integer)
   (p-start    : :fixnum)
   (p-len      : :fixnum))
  transparent: #t
  final: #t)

;; Model-blind BOS-exact leading token strip count:
;; strips strictly `bos-len` (`0` on BOS-free models, `1` on BOS models) iff `has-cut?`.
(def (ef-query-strip-bos-count (has-cut? : :boolean) (bos-len : :fixnum)) => :fixnum
  (if (and has-cut? (fx> bos-len 0)) bos-len 0))

;; Full 5-axis active-cut / branch-cache hit admission predicate.
(def (ef-cut-cache-key-match?
       stored-opt
       (req : ef-cut-cache-key)
       (live-epoch : :fixnum)
       (stored-tok-len : :fixnum)) => :boolean
  (and (ef-cut-cache-key? stored-opt)
       (fx> stored-tok-len 0)
       (let ((st (:- stored-opt ef-cut-cache-key)))
         (and (fx= (ef-cut-cache-key-corpus-epoch st) live-epoch)
              (fx= (ef-cut-cache-key-corpus-epoch req) live-epoch)
              (= (ef-cut-cache-key-cut-key st) (ef-cut-cache-key-cut-key req))
              (= (ef-cut-cache-key-content-digest st) (ef-cut-cache-key-content-digest req))
              (fx= (ef-cut-cache-key-tenant-tag st) (ef-cut-cache-key-tenant-tag req))
              (fx= (ef-cut-cache-key-cert-digest st) (ef-cut-cache-key-cert-digest req))))))

;; Pack an ordered list of `#(section-id v-start v-len phys-len)` into contiguous
;; physical GPU KV slots `[0 .. total-phys-len)` independent of arbitrary `1000M+`
;; virtual offsets. Returns `(values spans total-phys-len)`.
(def (ef-pack-virtual-cut-spans (entries : :list) (start-phys : :fixnum := 0))
  (let lp ((xs entries) (cur start-phys) (acc '()))
    (if (null? xs)
      (values (reverse acc) cur)
      (let* ((e    (:- (car xs) :vector))
             (sid  (:- (vector-ref e 0) :string))
             (vs   (:- (vector-ref e 1) :integer))
             (vl   (:- (vector-ref e 2) :integer))
             (plen (fxmax 0 (:- (vector-ref e 3) :fixnum))))
        (lp (cdr xs)
            (fx+ cur plen)
            (cons (make-ef-virtual-phys-span sid vs vl cur plen) acc))))))

;; Verify every physical span stays strictly inside `[0 .. max-phys-cap]`
;; and preserves contiguous monotone packing (`0` virtual-offset overflow!).
(def (ef-physical-spans-bounded? (spans : :list) (max-phys-cap : :fixnum)) => :boolean
  (let lp ((xs spans) (prev-end 0))
    (if (null? xs)
      (fx<= prev-end max-phys-cap)
      (let* ((sp (:- (car xs) ef-virtual-phys-span))
             (ps (ef-virtual-phys-span-p-start sp))
             (pl (ef-virtual-phys-span-p-len sp))
             (pe (fx+ ps pl)))
        (if (and (fx>= ps prev-end) (fx>= pl 0) (fx<= pe max-phys-cap))
          (lp (cdr xs) pe)
          #f)))))

;; Multi-turn same-cut live-append KV continuation admissibility predicate.
;; Strictly rejects KV overflow, SWA ring wraparound, or defeated/switched cuts.
(def (ef-live-append-admissible?
       (same-cut? : :boolean)
       (has-new-defeats? : :boolean)
       (cut-len : :fixnum)
       (live-pos : :fixnum)
       (delta-toks : :fixnum)
       (max-gen : :fixnum)
       (max-phys-seq : :fixnum)
       (swa-ceiling : :fixnum := 0)) => :boolean
  (let ((need (fx+ live-pos (fx+ (fxmax 0 delta-toks) (fxmax 0 max-gen)))))
    (and same-cut?
         (not has-new-defeats?)
         (fx> cut-len 0)
         (fx>= live-pos cut-len)
         (fx<= need max-phys-seq)
         (or (fx<= swa-ceiling 0) (fx<= need swa-ceiling)))))

;; Selective `DRed` blast-cone overlap check for cached `EMMU-KV` branches.
(def (ef-branch-intersects-blast? (cut-ids : :list) (blast-ids : :list)) => :boolean
  (if (or (null? cut-ids) (null? blast-ids))
    #f
    (let ((bht (make-hash-table)))
      (for-each (lambda (bid) (hash-put! bht bid #t)) blast-ids)
      (let lp ((xs cut-ids))
        (cond
          ((null? xs) #f)
          ((hash-key? bht (car xs)) #t)
          (else (lp (cdr xs))))))))

;; Superblock tape-cache runtime-buffer-handle UAF isolation (`EF-7a`, `[RED-NEG-EF-9]`).
(def (ef-sb-cache-runtime-bufs-match?
       (c-tokb : :fixnum) (c-planb : :fixnum) (c-mtmp : :fixnum) (c-ooppb : :fixnum)
       (l-tokb : :fixnum) (l-planb : :fixnum) (l-mtmp : :fixnum) (l-ooppb : :fixnum)) => :boolean
  (and (fx= c-tokb l-tokb)
       (fx= c-planb l-planb)
       (fx= c-mtmp l-mtmp)
       (fx= c-ooppb l-ooppb)))

;; Heterogeneous per-layer slot-cap scan bound (`EF-8a`, `[RED-NEG-EF-10]`).
(def (ef-effective-layer-scan-bound (requested-cap : :fixnum) (actual-layer-len : :fixnum)) => :fixnum
  (fxmax 0 (fxmin requested-cap actual-layer-len)))

(.def EmmuKv1000mFollowUpClosure.
  feature-name:                'emmu-kv-1000m-followup-and-causal-cut-closure
  implementation-name:         'bos-exact-framing-5axis-cut-v2p-bijection-live-append-gate
  max-episodic-turns:          +ef-default-max-episodic-turns+
  query-strip-bos-count:       ef-query-strip-bos-count
  cut-cache-key-match?:        ef-cut-cache-key-match?
  pack-virtual-cut-spans:      ef-pack-virtual-cut-spans
  physical-spans-bounded?:     ef-physical-spans-bounded?
  live-append-admissible?:     ef-live-append-admissible?
  branch-intersects-blast?:    ef-branch-intersects-blast?
  sb-cache-runtime-bufs-match?: ef-sb-cache-runtime-bufs-match?
  effective-layer-scan-bound:  ef-effective-layer-scan-bound)

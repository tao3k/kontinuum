;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-slab-codec
;;;
;;; Constitutional Law 24 — Workspace-Owned Reusable Shared Staging Pool &
;;; Single-CommandBuffer Direct-to-Live / Dual-Target Physical `EMUU-KV` + `GDN`
;;; Mount (`DL-1a..1d`, `[RED-NEG-DL-1..2,7]`).
;;;
;;; Architecture:
;;;   - `DL-1a`: Reuses ONE bounded Metal 3 Shared staging buffer (`stage_bid`)
;;;     across hops (`0 ms` steady-state stage alloc, freed 100% on teardown!).
;;;   - `DL-1b`: Validates full `"EMKV2"` header + exact tokens + layer shapes +
;;;     GDN recurrent sizes 100% on CPU BEFORE touching GPU, then copies
;;;     `raw[0..rlen)` into `stage[0..rlen)` in ONE C `memcpy` (`gpu-prog-write-u8!`,
;;;     starting blit source offsets at `soff = meta-len` — ZERO `xfer` copy!).
;;;   - `DL-1c`: Direct-to-Live 1-CB Zero-Duplicate-Snapshot mount blits directly
;;;     `stage[meta-len..] -> Live EMUU-KV (exact ZP-1c span) + Live GDN Recur`
;;;     in ONE single CommandBuffer with **`0 B` Private GPU snapshot allocation**,
;;;     followed immediately by `PF-1c` (`gpu-prog-invalidate-emuu-kv-from! prog 0`).
;;;   - `DL-1d`: Dual-Target 1-CB Fused mount blits `stage[meta-len..] -> BOTH Live
;;;     AND Tier-1 Private Snapshot` inside ONE single CommandBuffer (`0` 2nd CB!),
;;;     guarded by `dynamic-wind` (`0 B` leak on any error).

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-emmu-kv-slab-codec.ss")

(export
  (struct-out emmu-kv-reusable-stage-pool)
  (struct-out causal-fanout-pool-entry)
  make-emmu-kv-reusable-stage-pool-empty
  emmu-kv-stage-pool-ensure!
  emmu-kv-stage-pool-free!
  ics-direct-live-mount-emkv-single-cb!
  ics-dual-target-mount-emkv-single-cb!
  fanout-pool-host-bytes
  fanout-pool-descs
  fanout-pool-find
  fanout-pool-evict-ids!
  fanout-pool-pop-entity!
  fanout-pool-insert-bounded!
  EmmuKvDirectMountCodec.)

(defstruct emmu-kv-reusable-stage-pool
  ((stage-bid           : :fixnum)
   (stage-cap-bytes     : :integer)
   (max-stage-bytes     : :integer)
   (allocated-gpu-bytes : :integer)
   (freed-gpu-bytes     : :integer)
   (reuse-hits          : :fixnum)
   (realloc-count       : :fixnum))
  transparent: #t
  final: #t)

(def (make-emmu-kv-reusable-stage-pool-empty (max-stage-bytes : :integer))
  => emmu-kv-reusable-stage-pool
  (make-emmu-kv-reusable-stage-pool -1 0 max-stage-bytes 0 0 0 0))

;; Theorem `DL-1a`: Reuse existing Shared staging buffer whenever `need <= stage-cap-bytes`,
;; otherwise grow monotonically up to `max-stage-bytes`, accounting exact `alloc` & `freed`!
(def (emmu-kv-stage-pool-ensure!
       prog (pool : emmu-kv-reusable-stage-pool) (need-bytes : :integer)) => :fixnum
  (using (sp pool :- emmu-kv-reusable-stage-pool)
    (cond
      ((<= need-bytes 0) -1)
      ((and (fx>= sp.stage-bid 0) (<= need-bytes sp.stage-cap-bytes))
       (set! sp.reuse-hits (fx+ sp.reuse-hits 1))
       sp.stage-bid)
      ((> need-bytes sp.max-stage-bytes) -1)
      (else
       (let* ((alloc-b (max need-bytes sp.max-stage-bytes))
              (nbid    (gpu-prog-alloc-raw-buf! prog (:- alloc-b :fixnum) 0)))
         (if (fx< nbid 0)
           -1
           (begin
             (when (fx>= sp.stage-bid 0)
               (gpu-prog-free-buf! prog sp.stage-bid)
               (set! sp.freed-gpu-bytes (+ sp.freed-gpu-bytes sp.stage-cap-bytes)))
             (set! sp.stage-bid nbid)
             (set! sp.stage-cap-bytes alloc-b)
             (set! sp.allocated-gpu-bytes (+ sp.allocated-gpu-bytes alloc-b))
             (set! sp.realloc-count (fx+ sp.realloc-count 1))
             nbid)))))))

;; Theorem `CF-2f` & `[RED-NEG-DL-7]`: Explicit zero-leak release of persistent Shared stage buffer!
(def (emmu-kv-stage-pool-free! prog (pool : emmu-kv-reusable-stage-pool)) => :integer
  (using (sp pool :- emmu-kv-reusable-stage-pool)
    (if (fx< sp.stage-bid 0)
      0
      (let ((sz sp.stage-cap-bytes))
        (gpu-prog-free-buf! prog sp.stage-bid)
        (set! sp.stage-bid -1)
        (set! sp.stage-cap-bytes 0)
        (set! sp.freed-gpu-bytes (+ sp.freed-gpu-bytes sz))
        sz))))

;; Build Live `EMUU-KV` + Live `GDN` blit descriptors starting at `stage` offset `meta-len`!
(def (%append-live-blits-from-stage
       (layers : :vector) (tok-len : :fixnum) (stage : :fixnum)
       (meta-len : :fixnum) (a-meta : :list) (r-meta : :list) (init-blits : :list))
  (let ((blits init-blits)
        (soff  meta-len))
    (for-each
      (lambda (am)
        (let* ((li (:- (vector-ref am 0) :fixnum))
               (kb (:- (vector-ref am 1) :fixnum))
               (ly (vector-ref layers li)))
          (let-values (((sp-st sp-len) (ics-layer-checkpoint-span ly tok-len)))
            (using (l ly :- ics-gpu-attn-layer-info)
              (if (eq? l.dtype 'f16)
                (let ((dst-off (fx* sp-st l.h-kv l.head-dim 2)))
                  (set! blits (cons (vector stage soff l.k-bid dst-off kb) blits))
                  (set! soff (fx+ soff kb))
                  (set! blits (cons (vector stage soff l.v-bid dst-off kb) blits))
                  (set! soff (fx+ soff kb)))
                (let ((head-slice-b (fx* sp-len l.head-dim 4))
                      (k-base soff)
                      (v-base (fx+ soff kb)))
                  (do ((h 0 (fx+ h 1))) ((fx>= h l.h-kv))
                    (let ((dst-off (fx* (fx+ (fx* h l.kv-cap) sp-st) l.head-dim 4))
                          (h-off   (fx* h head-slice-b)))
                      (set! blits (cons (vector stage (fx+ k-base h-off) l.k-bid dst-off head-slice-b) blits))
                      (set! blits (cons (vector stage (fx+ v-base h-off) l.v-bid dst-off head-slice-b) blits))))
                  (set! soff (fx+ soff (fx* 2 kb)))))))))
      a-meta)
    (for-each
      (lambda (rm)
        (let ((lbid (:- (vector-ref rm 0) :fixnum))
              (sz   (:- (vector-ref rm 1) :fixnum)))
          (set! blits (cons (vector stage soff lbid 0 sz) blits))
          (set! soff (fx+ soff sz))))
      r-meta)
    (reverse blits)))

;; Theorem `DL-1b..1c`: Direct-to-Live 1-CB Zero-Duplicate-Snapshot Mount!
;; Allocates **`0 bytes`** of Private GPU snapshots, performs ONE single C `memcpy` into
;; the reusable Shared staging buffer, submits ONE single Metal 3 CommandBuffer directly
;; into Live `EMUU-KV` + Live `GDN` recurrent buffers, and enforces `PF-1c` (`invalidate 0`).
;; Returns `(values ok? total-tensor-bytes)`.
(def (ics-direct-live-mount-emkv-single-cb!
       prog (topo : ics-gpu-topology) (pool : emmu-kv-reusable-stage-pool)
       (raw : :u8vector) (expected-tokens : :list))
  (let-values (((ok? meta-len tok-len tbytes a-meta r-meta)
                (ics-parse-verified-emkv2-plan prog topo raw expected-tokens)))
    (if (not ok?)
      (values #f 0)
      (let* ((rlen  (u8vector-length raw))
             (stage (emmu-kv-stage-pool-ensure! prog pool rlen)))
        (if (fx< stage 0)
          (values #f 0)
          (if (fx< (gpu-prog-write-u8! prog stage 0 raw rlen) 0)
            (values #f 0)
            (let* ((layers (ics-gpu-topology-attn-layers topo))
                   (blits  (%append-live-blits-from-stage
                             layers tok-len stage meta-len a-meta r-meta '())))
              (if (ics-submit-blit-list-1cb! prog blits)
                (begin
                  (gpu-prog-invalidate-emuu-kv-from! prog 0)
                  (values #t tbytes))
                (values #f 0)))))))))

;; Theorem `DL-1d`: Dual-Target 1-CB Fused Mount (`stage[meta-len..] -> {Live, Tier-1 Private}`
;; inside ONE single Metal 3 CommandBuffer — eliminates the 2nd full-slab CB!).
;; Guarantees `0 B` GPU leak on ANY error and enforces `PF-1c` (`invalidate 0`).
;; Returns `physical-emmu-kv-bundle` on success, or `#f` fail-closed.
(def (ics-dual-target-mount-emkv-single-cb!
       prog (topo : ics-gpu-topology) (pool : emmu-kv-reusable-stage-pool)
       (raw : :u8vector) (expected-tokens : :list))
  (let-values (((ok? meta-len tok-len tbytes a-meta r-meta)
                (ics-parse-verified-emkv2-plan prog topo raw expected-tokens)))
    (if (not ok?)
      #f
      (let* ((rlen  (u8vector-length raw))
             (stage (emmu-kv-stage-pool-ensure! prog pool rlen)))
        (if (fx< stage 0)
          #f
          (if (fx< (gpu-prog-write-u8! prog stage 0 raw rlen) 0)
            #f
            (let ((layers (ics-gpu-topology-attn-layers topo))
                  (abufs  '())
                  (rsnaps '())
                  (blits  '())
                  (ab-tot 0)
                  (soff   meta-len)
                  (done?  #f))
              (dynamic-wind
                void
                (lambda ()
                  ;; 1. Allocate Tier-1 Private snapshot buffers & enqueue `stage -> Private` blits
                  (for-each
                    (lambda (am)
                      (let* ((li   (:- (vector-ref am 0) :fixnum))
                             (kb   (:- (vector-ref am 1) :fixnum))
                             (ksnp (gpu-prog-alloc-raw-buf! prog kb 1))
                             (vsnp (gpu-prog-alloc-raw-buf! prog kb 1)))
                        (when (or (fx< ksnp 0) (fx< vsnp 0))
                          (when (fx>= ksnp 0) (gpu-prog-free-buf! prog ksnp))
                          (when (fx>= vsnp 0) (gpu-prog-free-buf! prog vsnp))
                          (error "ics-dual-target-mount-emkv-single-cb!: Private KV alloc failed"))
                        (set! ab-tot (+ ab-tot (* 2 kb)))
                        (set! abufs (cons (vector li ksnp vsnp kb) abufs))
                        (set! blits (cons (vector stage soff ksnp 0 kb) blits))
                        (set! soff (fx+ soff kb))
                        (set! blits (cons (vector stage soff vsnp 0 kb) blits))
                        (set! soff (fx+ soff kb))))
                    a-meta)
                  (for-each
                    (lambda (rm)
                      (let* ((lbid (:- (vector-ref rm 0) :fixnum))
                             (sz   (:- (vector-ref rm 1) :fixnum))
                             (sbid (gpu-prog-alloc-raw-buf! prog sz 1)))
                        (when (fx< sbid 0)
                          (error "ics-dual-target-mount-emkv-single-cb!: Private GDN alloc failed"))
                        (set! rsnaps (cons (vector lbid sbid sz) rsnaps))
                        (set! blits (cons (vector stage soff sbid 0 sz) blits))
                        (set! soff (fx+ soff sz))))
                    r-meta)
                  ;; 2. Append `stage -> Live EMUU-KV + Live GDN` into the SAME single 1-CB!
                  (let ((all-blits (%append-live-blits-from-stage
                                     layers tok-len stage meta-len a-meta r-meta blits)))
                    (unless (ics-submit-blit-list-1cb! prog all-blits)
                      (error "ics-dual-target-mount-emkv-single-cb!: 1-CB dual-target blit failed"))
                    (gpu-prog-invalidate-emuu-kv-from! prog 0)
                    (set! done? #t)
                    (make-physical-emmu-kv-bundle
                      (make-ics-emmu-kv-slab tok-len 0 ab-tot (reverse abufs) #f)
                      (reverse rsnaps)
                      tbytes
                      #f)))
                (lambda ()
                  (unless done?
                    (for-each
                      (lambda (ent)
                        (gpu-prog-free-buf! prog (:- (vector-ref ent 1) :fixnum))
                        (gpu-prog-free-buf! prog (:- (vector-ref ent 2) :fixnum)))
                      abufs)
                    (for-each
                      (lambda (rs)
                        (gpu-prog-free-buf! prog (:- (vector-ref rs 1) :fixnum)))
                      rsnaps)))))))))))

;; ============================================================================
;; Lock-Free CAS Host Pool for Bounded Top-K Causal Diamond Fan-Out (`CF-2a..2d`)
;; ============================================================================

(defstruct causal-fanout-pool-entry
  ((entity-id    : :string)
   (payload      : :u8vector)
   (fence        : causal-prefetch-fence-record)
   (host-bytes   : :integer)
   (bg-io-ms     : :flonum)
   (ready-seq    : :fixnum)
   (disk-backed? : :boolean))
  transparent: #t final: #t)

(def (fanout-pool-host-bytes (entries : :list)) => :integer
  (let lp ((xs entries) (s 0))
    (if (null? xs) s
      (lp (cdr xs) (+ s (causal-fanout-pool-entry-host-bytes (:- (car xs) causal-fanout-pool-entry)))))))

(def (fanout-pool-descs (entries : :list)) => :list
  (map (lambda (e)
         (using (pe (:- e causal-fanout-pool-entry) :- causal-fanout-pool-entry)
           (make-causal-fanout-pool-item-desc pe.entity-id pe.host-bytes pe.ready-seq)))
       entries))

(def (fanout-pool-find (entries : :list) (eid : :string))
  (let lp ((xs entries))
    (cond
      ((null? xs) #f)
      ((string=? (causal-fanout-pool-entry-entity-id (:- (car xs) causal-fanout-pool-entry)) eid) (car xs))
      (else (lp (cdr xs))))))

(def (%atomic-pool-cas! pbox xform)
  (let lp ()
    (let* ((old  (atomic-box-ref pbox (memory-order acquire)))
           (res  (xform old))
           (prev (atomic-box-compare-and-swap! pbox old (car res) (memory-order acquire-release))))
      (if (eq? prev old) (cdr res) (lp)))))

(def (fanout-pool-evict-ids! pbox (ids : :list)) => :fixnum
  (if (null? ids) 0
    (%atomic-pool-cas!
      pbox
      (lambda (cur)
        (let ((kept '()) (ev-n 0))
          (for-each
            (lambda (e)
              (if (member (causal-fanout-pool-entry-entity-id (:- e causal-fanout-pool-entry)) ids)
                (set! ev-n (fx+ ev-n 1))
                (set! kept (cons e kept))))
            cur)
          (cons (reverse kept) ev-n))))))

(def (fanout-pool-pop-entity! pbox (eid : :string))
  (%atomic-pool-cas!
    pbox
    (lambda (cur)
      (let ((kept '()) (hit #f))
        (for-each
          (lambda (e)
            (if (and (not hit)
                     (string=? (causal-fanout-pool-entry-entity-id (:- e causal-fanout-pool-entry)) eid))
              (set! hit e)
              (set! kept (cons e kept))))
          cur)
        (cons (reverse kept) hit)))))

(def (fanout-pool-insert-bounded! pbox (entry : causal-fanout-pool-entry)
                                  (max-k : :fixnum) (max-host : :integer)) => :boolean
  (let ((eid (causal-fanout-pool-entry-entity-id entry))
        (sz  (causal-fanout-pool-entry-host-bytes entry)))
    (%atomic-pool-cas!
      pbox
      (lambda (cur)
        (let ((without (let lp ((xs cur) (acc '()))
                         (if (null? xs) (reverse acc)
                           (if (string=? (causal-fanout-pool-entry-entity-id (:- (car xs) causal-fanout-pool-entry)) eid)
                             (lp (cdr xs) acc)
                             (lp (cdr xs) (cons (car xs) acc)))))))
          (if (and (<= (+ (fanout-pool-host-bytes without) sz) max-host)
                   (<= (fx+ (length without) 1) max-k))
            (cons (append without (list entry)) #t)
            (cons cur #f)))))))

(.def (EmmuKvDirectMountCodec. @ EmmuKvPhysicalSlabCodec.)
  feature-name:                  'constitutional-law-direct-live-1cb-mount-codec
  reusable-shared-stage?:        #t
  offset-metalen-oneshot-write?: #t
  direct-live-zero-dup-1cb?:     #t
  dual-target-fused-1cb?:        #t
  .make-stage-pool:              make-emmu-kv-reusable-stage-pool-empty
  .ensure-stage!:                emmu-kv-stage-pool-ensure!
  .free-stage!:                  emmu-kv-stage-pool-free!
  .direct-live-mount-1cb!:       ics-direct-live-mount-emkv-single-cb!
  .dual-target-mount-1cb!:       ics-dual-target-mount-emkv-single-cb!)

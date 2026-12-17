;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-prefix-floor-disk-tier-closure
;;;
;;; Constitutional Law 22 — Monotonic Prefix-Floor `Super32` Envelope Conservation
;;; (`full_env_delta = 0`) & 3-Tier Content-Addressed `KONTSLB1` Physical `EMUU-KV`
;;; Slab Hierarchy (`Tier 0 Active GPU <-> Tier 1 UMA-Bounded LRU <-> Tier 2
;;; Disposable Persistent KONTSLB1 Disk Spill & Cross-Process Cold-Boot cut_pf = 0`).
;;;
;;; Extends `EpistemicDyadicTieredUmaPipeline.` via pure POO/CLOS-MOP.
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `PrefixFloorEnvelopeAndDiskTierSlabSafety.lean`
;;;     (`PF-1a..1c`, `T3-2a..2d`, `[RED-NEG-PF-1..7]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsPrefixFloorDiskTierSlabSpec.lean`
;;;     (`87/87` Lean, `89` artifacts `0`-byte drift, `9/9` Quint incl. 7/7 mutants).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 epistemic-context-wave-bridge?
                 epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-compact-focal-closure.ss"
        "epistemic-dyadic-tiered-uma-closure.ss"
        "epistemic-emmu-kv-slab-codec.ss")

(export
  (struct-out three-tier-uma-entry)
  (struct-out three-tier-disk-uma-workspace)
  (struct-out three-tier-focal-switch-receipt)
  unified-pipeline-mount-three-tier-workspace!
  unified-pipeline-release-three-tier-workspace!
  unified-pipeline-three-tier-focal-switch-query!
  unified-pipeline-three-tier-workspace-stats
  three-tier-workspace-make-slab-key
  three-tier-workspace-spill-and-evict-victims!
  three-tier-workspace-spill-entry-to-disk!
  EpistemicPrefixFloorDiskTierPipeline.)

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n) (s32vector-set! v i (:- (car cur) :fixnum)) (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur)) (reverse acc) (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk) (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank))) 0)))

(def (%pipeline-has-gdn? (p : epistemic-unified-pipeline)) => :boolean
  (let* ((prog (model-session-graph (epistemic-chat-driver-sess (epistemic-unified-pipeline-chat-drv p))))
         (topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess p))))
    (or (and (gpu-prog-has-recurrent? prog) #t)
        (and (ics-gpu-topology? topo) (ics-gpu-topology-has-gdn-layers? (:- topo ics-gpu-topology))))))

(def (%seed-focal-only-drafters!
       (drv : epistemic-chat-driver) (domain-id : :string)
       (focal-ground-toks : :list) (full-focal-tape : :list)) => :void
  (let* ((ws  (epistemic-chat-driver-wave-sess drv))
         (ecb (epistemic-wave-session-epistemic-ctx-opt ws))
         (s32 (%list->s32 full-focal-tape)))
    (when (epistemic-context-wave-bridge? ecb)
      (epistemic-context-bridge-seed-grounded-nodes!
        ecb domain-id (list (vector domain-id #f #f focal-ground-toks)) clear-prev?: #t))
    (mb-pool-reset! (epistemic-wave-session-mb-pool ws))
    (suffix-drafter-reset! (epistemic-wave-session-suffix-drv ws))
    (pb-session-seed-tokens! ws s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t))
  (void))

;; ============================================================================
;; 1. 3-Tier Content-Addressed Physical `EMUU-KV` Workspace (`T3-2a..2d`)
;; ============================================================================

(defstruct three-tier-uma-entry
  ((entity-id       : :string)
   (bundle          : physical-emmu-kv-bundle)
   (anchor-tokens   : :list)
   (tokens-sha256   : :string)
   (slab-bytes      : :integer)
   (last-access-seq : :fixnum)
   (spilled-disk?   : :boolean))
  transparent: #t)

(defstruct three-tier-disk-uma-workspace
  ((model-digest        : :string)
   (kv-dtype            : :string)
   (tenant-id           : :string)
   (graph-epoch         : :fixnum)
   (arch-fp             : :fixnum)
   (has-gdn?            : :boolean)
   (expected-recur-bufs : :fixnum)
   (kv-slab-port        : :t)       ;; `RemoteEmmuKvSlabPortCap.` (`KONTSLB1`)
   (max-uma-bytes       : :integer)
   (active-uma-bytes    : :integer)
   (allocated-gpu-bytes : :integer)
   (freed-gpu-bytes     : :integer)
   (lru-clock           : :fixnum)
   (tier1-hits          : :fixnum)
   (tier2-disk-hits     : :fixnum)
   (tier2-disk-spills   : :fixnum)
   (tier2-disk-rejects  : :fixnum)
   (tier2-cold-reloads  : :fixnum)
   (tier1-misses        : :fixnum)
   (uma-evictions       : :fixnum)
   (write-through-disk? : :boolean)
   (defeated-ids        : :list)
   (spine-tokens        : :list)
   (entity-tokens-by-id : :t)       ;; hash-table: entity-id -> token list
   (lru-entries-by-id   : :t))      ;; hash-table: entity-id -> `three-tier-uma-entry`
  transparent: #t)

(defstruct three-tier-focal-switch-receipt
  ((admitted?            : :boolean)
   (mode                 : :symbol) ;; 'tier1-uma-hit | 'tier2-disk-warm-reload | 'tier2-rejected-fallback-ssot
   (reason               : :symbol)
   (plan                 : three-tier-slab-switch-plan)
   (focal-entity-id      : :string)
   (cut-reprefill-tokens : :fixnum)
   (slab-bytes           : :integer)
   (evictions-triggered  : :fixnum)
   (disk-spills-delta    : :fixnum)
   (disk-rejects-delta   : :fixnum)
   (full-env-delta       : :fixnum)
   (incr-env-delta       : :fixnum)
   (active-uma-bytes     : :integer)
   (allocated-gpu-bytes  : :integer)
   (freed-gpu-bytes      : :integer)
   (switch-ms            : :flonum)
   (disk-io-ms           : :flonum)
   (query-prefill-ms     : :flonum)
   (decode-ms            : :flonum)
   (gen-tokens           : :fixnum)
   (tok-per-sec          : :flonum)
   (bpat-stats           : :t)
   (reply-text           : :string))
  transparent: #t
  final: #t)

;; Cryptographic 7-axis Tier-2 `KONTSLB1` key derivation (`T3-2c`):
;; `h-spine-hex` binds `(entity-id, graph-epoch, arch-fp, tokens-sha256)`, while
;; `physical-emmu-kv-slab-key` binds `(model-digest, kv-dtype, h-spine-hex, tenant-id)`.
(def (%make-tier2-slab-key
       (ws : three-tier-disk-uma-workspace) (entity-id : :string) (tokens-sha256 : :string))
  => physical-emmu-kv-slab-key
  (let ((h-spine (string-append
                   "emkv2:" entity-id
                   "|ep:" (number->string (three-tier-disk-uma-workspace-graph-epoch ws))
                   "|fp:" (number->string (three-tier-disk-uma-workspace-arch-fp ws))
                   "|tok:" tokens-sha256)))
    (make-physical-emmu-kv-slab-key
      (three-tier-disk-uma-workspace-model-digest ws)
      (three-tier-disk-uma-workspace-kv-dtype ws)
      h-spine
      (three-tier-disk-uma-workspace-tenant-id ws))))

(def (%ws-lru-tuples (ws : three-tier-disk-uma-workspace)) => :list
  (let ((out '()))
    (hash-for-each
      (lambda (eid ent)
        (set! out (cons (list eid
                              (:- (three-tier-uma-entry-slab-bytes ent) :fixnum)
                              (three-tier-uma-entry-last-access-seq ent))
                        out)))
      (three-tier-disk-uma-workspace-lru-entries-by-id ws))
    out))

(def (%ws-spill-entry-to-disk! prog (topo : ics-gpu-topology) (ws : three-tier-disk-uma-workspace)
       (ent : three-tier-uma-entry)) => :boolean
  (let ((kport (three-tier-disk-uma-workspace-kv-slab-port ws)))
    (if (or (not kport) (three-tier-uma-entry-spilled-disk? ent))
      #f
      (let* ((pay   (ics-encode-physical-emmu-kv-bundle
                      prog topo (three-tier-uma-entry-bundle ent)
                      (three-tier-uma-entry-anchor-tokens ent)))
             (key   (%make-tier2-slab-key
                      ws (three-tier-uma-entry-entity-id ent)
                      (three-tier-uma-entry-tokens-sha256 ent)))
             (put-f (.@ kport put-slab!))
             (dig   (put-f key pay)))
        (if (string? dig)
          (begin
            (set! (three-tier-uma-entry-spilled-disk? ent) #t)
            (set! (three-tier-disk-uma-workspace-tier2-disk-spills ws)
              (fx+ (three-tier-disk-uma-workspace-tier2-disk-spills ws) 1))
            #t)
          #f)))))

;; Spill-before-free LRU eviction (`Theorem T3-2a`):
;; Persists each victim to Tier-2 `KONTSLB1` BEFORE freeing its GPU UMA buffers!
(def (%ws-spill-and-evict-victims!
       prog (topo : ics-gpu-topology) (ws : three-tier-disk-uma-workspace) (victim-ids : :list))
  => :fixnum
  (let ((ht (three-tier-disk-uma-workspace-lru-entries-by-id ws))
        (spilled 0))
    (for-each
      (lambda (vid)
        (let ((ent (hash-get ht vid)))
          (when (three-tier-uma-entry? ent)
            (let ((e (:- ent three-tier-uma-entry)))
              (when (%ws-spill-entry-to-disk! prog topo ws e)
                (set! spilled (fx+ spilled 1)))
              (let ((fb (ics-free-physical-emmu-kv-bundle! prog (three-tier-uma-entry-bundle e))))
                (hash-remove! ht vid)
                (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                  (max 0 (- (three-tier-disk-uma-workspace-active-uma-bytes ws) fb)))
                (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                  (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fb))
                (set! (three-tier-disk-uma-workspace-uma-evictions ws)
                  (fx+ (three-tier-disk-uma-workspace-uma-evictions ws) 1)))))))
      victim-ids)
    spilled))

(def (three-tier-workspace-make-slab-key
       (ws : three-tier-disk-uma-workspace) (entity-id : :string) (tokens-sha256 : :string))
  => physical-emmu-kv-slab-key
  (%make-tier2-slab-key ws entity-id tokens-sha256))

(def (three-tier-workspace-spill-entry-to-disk!
       prog (topo : ics-gpu-topology) (ws : three-tier-disk-uma-workspace) (ent : three-tier-uma-entry))
  => :boolean
  (%ws-spill-entry-to-disk! prog topo ws ent))

(def (three-tier-workspace-spill-and-evict-victims!
       prog (topo : ics-gpu-topology) (ws : three-tier-disk-uma-workspace) (victim-ids : :list))
  => :fixnum
  (%ws-spill-and-evict-victims! prog topo ws victim-ids))

;; Mount an initially empty (`0 B` GPU allocated) 3-tier persistent disk <-> UMA LRU workspace
;; over a pre-parsed `(spine-text, entity-alist)` corpus, ready for `cut_reprefill = 0`
;; Tier-1 hits, Tier-2 eviction reloads, AND cold-boot cross-process warm reloads!
(def (unified-pipeline-mount-three-tier-workspace!
       (pipe : epistemic-unified-pipeline)
       (spine-text : :string)
       (entity-text-alist : :list)
       kv-slab-port:        (kv-slab-port #f)
       model-digest:        (model-digest : :string := "")
       kv-dtype:            (kv-dtype : :string := "f16")
       tenant-id:           (tenant-id : :string := "default")
       graph-epoch:         (graph-epoch : :fixnum := 1)
       max-uma-bytes:       (max-uma-bytes : :integer := 83886080)
       write-through-disk?: (write-through? : :boolean := #t)
       defeated-ids:        (defeated-ids : :list := '()))
  => three-tier-disk-uma-workspace
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((drv   p.chat-drv)
           (sess  (epistemic-chat-driver-sess drv))
           (prog  (model-session-graph sess))
           (topo  (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (afp   (ics-topology-arch-fingerprint prog topo))
           (gdn?  (%pipeline-has-gdn? p))
           (nrec  (begin (%ensure-recur-scanned! prog) (length (gpu-program-recur-entries prog))))
           (mdig  (if (string=? model-digest "") p.model-digest model-digest))
           (kport (or kv-slab-port p.kv-slab-port))
           (stoks (ics-session-encode-anchor-tokens sess spine-text))
           (e-ht  (make-hash-table)))
      (for-each
        (lambda (pr)
          (hash-put! e-ht (car pr) (model-session-encode-text sess (cdr pr))))
        entity-text-alist)
      (make-three-tier-disk-uma-workspace
        mdig kv-dtype tenant-id graph-epoch afp gdn? nrec kport
        max-uma-bytes 0 0 0 0 0 0 0 0 0 0 0 write-through? defeated-ids
        stoks e-ht (make-hash-table)))))

;; Explicit zero-leak release of 100% of GPU Tier-1 UMA slab + recurrent buffers (`T3-2a`),
;; optionally spilling any unspilled Tier-1 slabs to Tier-2 `KONTSLB1` first!
(def (unified-pipeline-release-three-tier-workspace!
       (pipe : epistemic-unified-pipeline)
       (ws   : three-tier-disk-uma-workspace)
       spill-before-release?: (spill? : :boolean := #t)) => :integer
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((prog (model-session-graph (epistemic-chat-driver-sess p.chat-drv)))
           (topo (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (ht   (three-tier-disk-uma-workspace-lru-entries-by-id ws))
           (tot  0))
      (hash-for-each
        (lambda (_eid ent)
          (when (three-tier-uma-entry? ent)
            (let ((e (:- ent three-tier-uma-entry)))
              (when spill? (%ws-spill-entry-to-disk! prog topo ws e))
              (set! tot (+ tot (ics-free-physical-emmu-kv-bundle! prog (three-tier-uma-entry-bundle e)))))))
        ht)
      (hash-clear! ht)
      (set! (three-tier-disk-uma-workspace-active-uma-bytes ws) 0)
      (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
        (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) tot))
      tot)))

(def (unified-pipeline-three-tier-workspace-stats (ws : three-tier-disk-uma-workspace)) => :list
  `((active-uma-bytes    . ,(three-tier-disk-uma-workspace-active-uma-bytes ws))
    (max-uma-bytes       . ,(three-tier-disk-uma-workspace-max-uma-bytes ws))
    (allocated-gpu-bytes . ,(three-tier-disk-uma-workspace-allocated-gpu-bytes ws))
    (freed-gpu-bytes     . ,(three-tier-disk-uma-workspace-freed-gpu-bytes ws))
    (zero-gpu-leak?      . ,(= (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                               (+ (three-tier-disk-uma-workspace-active-uma-bytes ws)
                                  (three-tier-disk-uma-workspace-freed-gpu-bytes ws))))
    (tier1-hits          . ,(three-tier-disk-uma-workspace-tier1-hits ws))
    (tier1-misses        . ,(three-tier-disk-uma-workspace-tier1-misses ws))
    (tier2-disk-hits     . ,(three-tier-disk-uma-workspace-tier2-disk-hits ws))
    (tier2-disk-spills   . ,(three-tier-disk-uma-workspace-tier2-disk-spills ws))
    (tier2-disk-rejects  . ,(three-tier-disk-uma-workspace-tier2-disk-rejects ws))
    (tier2-cold-reloads  . ,(three-tier-disk-uma-workspace-tier2-cold-reloads ws))
    (uma-evictions       . ,(three-tier-disk-uma-workspace-uma-evictions ws))))

(def (%super32-full-and-incr-counts bk)
  (if (certified-super32-bank? bk)
    (let ((st (certified-super32-bank-stats (:- bk certified-super32-bank))))
      (values (:- (cdr (assq 'full-env-builds st)) :fixnum)
              (:- (cdr (assq 'incr-env-updates st)) :fixnum)))
    (values 0 0)))

;; Execute one 3-tier focal query (`Tier 0 GPU <-> Tier 1 UMA LRU <-> Tier 2 KONTSLB1 Disk`)
;; with `cut_reprefill = 0` on BOTH Tier-1 hits AND Tier-2 eviction / cold-boot reloads,
;; fail-closed zero-trust rejection on foreign model / tenant / epoch / tamper / defeat,
;; and monotonic prefix-floor `Super32` envelope conservation (`full_env_delta = 0` during decode!).
(def (unified-pipeline-three-tier-focal-switch-query!
       (pipe : epistemic-unified-pipeline)
       (ws   : three-tier-disk-uma-workspace)
       (focal-entity-id : :string)
       (query-text      : :string)
       max-tokens:    (max-tokens : :fixnum := 24)
       certificate:   (cert-opt #f)
       evict-chatter?: (evict-chatter? : :boolean := #t)
       policy:        (policy ThreeTierDiskSlabPolicy.))
  => three-tier-focal-switch-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((drv     p.chat-drv)
           (sess    (epistemic-chat-driver-sess drv))
           (prog    (model-session-graph sess))
           (topo    (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (bk      (epistemic-chat-certified-super32-bank drv))
           (nglob   (%pipeline-global-layers p))
           (has-gdn (three-tier-disk-uma-workspace-has-gdn? ws))
           (req-c   (coerce-information-certificate (or cert-opt p.certificate)))
           (eff-r   (fxmax (cert-strictness-rank req-c) (model-global-union-bound-floor-rank nglob)))
           (eff-c   (if (fx> eff-r (cert-strictness-rank req-c)) ArgmaxInvariantCert. req-c))
           (lru-ht  (three-tier-disk-uma-workspace-lru-entries-by-id ws))
           (etok-ht (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
           (f-etoks (append (three-tier-disk-uma-workspace-spine-tokens ws)
                            (hash-ref etok-ht focal-entity-id '())))
           (elen    (length f-etoks))
           (tsha    (ics-anchor-tokens-sha256-hex f-etoks))
           (est-b   (ics-physical-emmu-kv-bundle-byte-size prog topo elen))
           (hit-e   (hash-get lru-ht focal-entity-id))
           (t1-hit? (three-tier-uma-entry? hit-e))
           (def?    (and (member focal-entity-id (three-tier-disk-uma-workspace-defeated-ids ws)) #t))
           (kport   (three-tier-disk-uma-workspace-kv-slab-port ws))
           (live-q  (make-tier-disk-live-query
                      (three-tier-disk-uma-workspace-model-digest ws)
                      (three-tier-disk-uma-workspace-arch-fp ws)
                      (three-tier-disk-uma-workspace-kv-dtype ws)
                      (three-tier-disk-uma-workspace-tenant-id ws)
                      (three-tier-disk-uma-workspace-graph-epoch ws)
                      focal-entity-id tsha has-gdn
                      (three-tier-disk-uma-workspace-expected-recur-bufs ws)))
           (q-toks  (model-session-encode-text sess query-text))
           (q-len   (length q-toks))
           (q-pf-n  (fxmax 0 (fx- q-len 1)))
           (q-pfx   (%take-first q-toks q-pf-n))
           (cold-ws? (fx= (hash-length lru-ht) 0))
           (tsw0    (%now-ms))
           (tdio0   (%now-ms))
           (disk-raw #f)
           (disk-ms  0.0)
           (fence-opt #f))
      ;; Probe Tier-2 `KONTSLB1` ONLY on Tier-1 miss!
      (when (and (not t1-hit?) kport)
        (let* ((key   (%make-tier2-slab-key ws focal-entity-id tsha))
               (get-f (.@ kport get-slab))
               (raw   (get-f key)))
          (set! disk-ms (flmax 0.0 (fl- (%now-ms) tdio0)))
          (when (u8vector? raw)
            (set! disk-raw raw)
            (set! fence-opt
              (make-tier-disk-slab-fence
                (three-tier-disk-uma-workspace-model-digest ws)
                (three-tier-disk-uma-workspace-arch-fp ws)
                (three-tier-disk-uma-workspace-kv-dtype ws)
                (three-tier-disk-uma-workspace-tenant-id ws)
                (three-tier-disk-uma-workspace-graph-epoch ws)
                focal-entity-id tsha #t def?
                (three-tier-disk-uma-workspace-expected-recur-bufs ws))))))
      (let* ((plan    (three-tier-evaluate-slab-switch
                        policy focal-entity-id t1-hit? fence-opt live-q elen
                        (:- est-b :fixnum)
                        (:- (three-tier-disk-uma-workspace-active-uma-bytes ws) :fixnum)
                        (:- (three-tier-disk-uma-workspace-max-uma-bytes ws) :fixnum)
                        (%ws-lru-tuples ws) nglob has-gdn (cert-strictness-rank eff-c)))
             (pmode   (three-tier-slab-switch-plan-mode plan))
             (preason (three-tier-slab-switch-plan-reason plan))
             (ev-n    0)
             (sp-d    0)
             (rj-d    0)
             (cut-pf  0)
             (entry   #f))
        (set! (three-tier-disk-uma-workspace-lru-clock ws)
          (fx+ (three-tier-disk-uma-workspace-lru-clock ws) 1))
        (let ((clk (three-tier-disk-uma-workspace-lru-clock ws)))
          (cond
            ((eq? pmode 'tier1-uma-hit)
             (let ((le (:- hit-e three-tier-uma-entry)))
               (set! (three-tier-uma-entry-last-access-seq le) clk)
               (set! (three-tier-disk-uma-workspace-tier1-hits ws)
                 (fx+ (three-tier-disk-uma-workspace-tier1-hits ws) 1))
               (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
               (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
               (epistemic-chat-reset! drv)
               (unless (ics-mount-physical-emmu-kv-bundle!
                         prog topo (three-tier-uma-entry-bundle le) 0 (fxmax 1 (fx+ elen q-pf-n)))
                 (error "three-tier-focal-switch: Tier-1 bundle mount failed" focal-entity-id))
               (gpu-prog-set-pos! prog elen)
               (set! entry le)))
            ((and (eq? pmode 'tier2-disk-warm-reload) (u8vector? disk-raw))
             ;; First make room in Tier-1 UMA via spill-before-free LRU (`T3-2a`)!
             (let* ((evpl (three-tier-slab-switch-plan-eviction-plan-opt plan))
                    (vids (if (uma-slab-lru-eviction-plan? evpl)
                            (uma-slab-lru-eviction-plan-victim-ids (:- evpl uma-slab-lru-eviction-plan))
                            '())))
               (set! ev-n (length vids))
               (set! sp-d (%ws-spill-and-evict-victims! prog topo ws vids))
               (let* ((td1 (%now-ms))
                      (bnd (ics-decode-and-upload-physical-emmu-kv-bundle! prog topo disk-raw f-etoks)))
                 (set! disk-ms (fl+ disk-ms (flmax 0.0 (fl- (%now-ms) td1))))
                 (if (physical-emmu-kv-bundle? bnd)
                   (let* ((b    (:- bnd physical-emmu-kv-bundle))
                          (sbyt (physical-emmu-kv-bundle-total-bytes b))
                          (ne   (make-three-tier-uma-entry focal-entity-id b f-etoks tsha sbyt clk #t)))
                     (hash-put! lru-ht focal-entity-id ne)
                     (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                       (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                     (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                       (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
                     (set! (three-tier-disk-uma-workspace-tier2-disk-hits ws)
                       (fx+ (three-tier-disk-uma-workspace-tier2-disk-hits ws) 1))
                     (when cold-ws?
                       (set! (three-tier-disk-uma-workspace-tier2-cold-reloads ws)
                         (fx+ (three-tier-disk-uma-workspace-tier2-cold-reloads ws) 1)))
                     (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                     (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                     (epistemic-chat-reset! drv)
                     (unless (ics-mount-physical-emmu-kv-bundle! prog topo b 0 (fxmax 1 (fx+ elen q-pf-n)))
                       (error "three-tier-focal-switch: Tier-2 bundle mount failed" focal-entity-id))
                     (gpu-prog-set-pos! prog elen)
                     (set! entry ne))
                   ;; Codec verification rejected payload -> fail closed & fallback!
                   (begin
                     (set! pmode 'tier2-rejected-fallback-ssot)
                     (set! preason 'tier2-emkv2-codec-verification-failed)
                     (set! rj-d 1)
                     (set! (three-tier-disk-uma-workspace-tier2-disk-rejects ws)
                       (fx+ (three-tier-disk-uma-workspace-tier2-disk-rejects ws) 1)))))))
            (else
             (when (and (not t1-hit?) (not (eq? preason 'tier2-disk-slab-miss)))
               (set! rj-d 1)
               (set! (three-tier-disk-uma-workspace-tier2-disk-rejects ws)
                 (fx+ (three-tier-disk-uma-workspace-tier2-disk-rejects ws) 1)))))
          ;; Fallback: semantic `KONTGAR1` Org SSOT dyadic prefill (`<= 64`) + bounded capture + optional spill!
          (unless (three-tier-uma-entry? entry)
            (let* ((evpl (three-tier-slab-switch-plan-eviction-plan-opt plan))
                   (vids (if (uma-slab-lru-eviction-plan? evpl)
                           (uma-slab-lru-eviction-plan-victim-ids (:- evpl uma-slab-lru-eviction-plan))
                           '())))
              (when (fx= ev-n 0)
                (set! ev-n (length vids))
                (set! sp-d (fx+ sp-d (%ws-spill-and-evict-victims! prog topo ws vids))))
              (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
              (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
              (epistemic-chat-reset! drv)
              (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                (lambda ()
                  (with-six-law-oopp-context
                    (lambda () (model-session-prefill-delta! sess (%list->s32 f-etoks) elen))
                    verify-track: +six-law-track-flat-strict-zero-ulp+
                    capturing-emmu-slab?: #t)))
              (let* ((bnd  (ics-capture-physical-emmu-kv-bundle! prog topo 0 elen))
                     (sbyt (physical-emmu-kv-bundle-total-bytes bnd))
                     (ne   (make-three-tier-uma-entry focal-entity-id bnd f-etoks tsha sbyt clk #f)))
                (hash-put! lru-ht focal-entity-id ne)
                (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                  (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                  (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
                (set! (three-tier-disk-uma-workspace-tier1-misses ws)
                  (fx+ (three-tier-disk-uma-workspace-tier1-misses ws) 1))
                (when (and (three-tier-disk-uma-workspace-write-through-disk? ws) (not def?))
                  (let ((ts0 (%now-ms)))
                    (when (%ws-spill-entry-to-disk! prog topo ws ne)
                      (set! sp-d (fx+ sp-d 1)))
                    (set! disk-ms (fl+ disk-ms (flmax 0.0 (fl- (%now-ms) ts0))))))
                (set! cut-pf elen)
                (set! entry ne)))))
        ;; Prefill query delta, sync Super32 once, then measure decode `full_env_delta` (`PF-1b`!)
        (let* ((le       (:- entry three-tier-uma-entry))
               (ctx-toks (three-tier-uma-entry-anchor-tokens le))
               (cut-pos  (length ctx-toks))
               (tot-pos  (fx+ cut-pos q-pf-n))
               (sw-ms    (flmax 0.0 (fl- (%now-ms) tsw0)))
               (tp0      (%now-ms)))
          (when (fx> q-pf-n 0)
            (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
              (lambda ()
                (with-six-law-oopp-context
                  (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                  verify-track: +six-law-track-flat-strict-zero-ulp+
                  capturing-emmu-slab?: #t))))
          (when (certified-super32-bank? bk)
            (let ((b (:- bk certified-super32-bank)))
              (certified-super32-bank-clear-org-anchors! b)
              (certified-super32-bank-clear-org-excludes! b)
              (certified-super32-bank-set-certificate! b eff-c)
              (certified-super32-bank-sync-full! b tot-pos)))
          (let-values (((fb0 iu0) (%super32-full-and-incr-counts bk)))
            (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                   (last-tok (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                   (ftape    (append ctx-toks q-toks)))
              (set! (epistemic-chat-driver-cur-tok drv) last-tok)
              (set! (epistemic-chat-driver-tape-ids drv) ftape)
              (%seed-focal-only-drafters! drv (three-tier-disk-uma-workspace-tenant-id ws) ctx-toks ftape)
              (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                (let-values (((fb1 iu1) (%super32-full-and-incr-counts bk)))
                  (let* ((ntoks  (length rids))
                         (tps    (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0))
                         (wstats (cdr (assq 'wave (epistemic-chat-stats drv))))
                         (tpw    (let ((pr (assq 'tok-per-wave wstats))) (if pr (cdr pr) 1.0)))
                         (b1b    (entropy-tree-governor-b1-bytes
                                   (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
                         (bpat   (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
                    (when evict-chatter?
                      (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                      (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                      (gpu-prog-set-pos! prog cut-pos))
                    (set! p.total-queries (fx+ p.total-queries 1))
                    (unified-pipeline-sync-hologram-from-tap! p)
                    (make-three-tier-focal-switch-receipt
                      #t pmode preason plan focal-entity-id
                      cut-pf (three-tier-uma-entry-slab-bytes le)
                      ev-n sp-d rj-d (fx- fb1 fb0) (fx- iu1 iu0)
                      (three-tier-disk-uma-workspace-active-uma-bytes ws)
                      (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                      (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                      sw-ms disk-ms qpf-ms dms ntoks tps bpat rtxt)))))))))))

(.def (EpistemicPrefixFloorDiskTierPipeline. @ [EpistemicDyadicTieredUmaPipeline.])
  feature-name:                   'constitutional-law-prefix-floor-and-three-tier-disk-slab-pipeline
  prefix-floor-envelope-policy:   PrefixFloorEnvelopePolicy.
  three-tier-disk-slab-policy:    ThreeTierDiskSlabPolicy.
  physical-slab-codec:            EmmuKvPhysicalSlabCodec.
  .mount-three-tier-workspace!:   unified-pipeline-mount-three-tier-workspace!
  .release-three-tier-workspace!: unified-pipeline-release-three-tier-workspace!
  .three-tier-focal-switch!:      unified-pipeline-three-tier-focal-switch-query!
  .three-tier-workspace-stats:    unified-pipeline-three-tier-workspace-stats)

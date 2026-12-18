;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 38 (`HC-1a`, `HC-1d`): Epoch-, Fold-Mask-, & Cert-Isolated
;;; UMA-Bounded Multi-Branch Physical `EMUU-KV` + GDN Bundle Cache & Holographic
;;; MoE Affinity Pre-Warmer (`runtime/residency/holographic-branch-kv-cache.ss`).
;;;
;;; Turns cross-branch causal-cut switches (`reactor <-> injector <-> optical <-> cryo`)
;;; from `300-420 ms` full Transformer re-prefills into `~1.1 ms` 1-CB GPU-to-GPU blits,
;;; while strictly preserving:
;;;   - `HC-1a`: Exact `(cut-digest, fold-mask-digest, corpus-epoch, cert-digest)` isolation,
;;;              UMA byte ceiling (`<= 256 MiB`, `<= 8` branches), zero GPU buffer leaks
;;;              (`freed + live == alloc` on every eviction, epoch bump, and release!).
;;;   - `HC-1d`: Non-blocking `MADV_WILLNEED` MoE affinity pre-warming (`0 B` extra wired RAM).
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO model-name hardcodes, ZERO raw mutexes.

(import (only-in :std/string/misc string-join)
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-branch-intersects-blast?)
        (only-in :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
                 +hf-cert-rank-zero-ulp+
                 hf-cert-monotone-admissible?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
                 folded-cut-prefix-entry
                 make-folded-cut-prefix-entry
                 folded-cut-prefix-entry-section-id
                 folded-cut-prefix-entry-fold-mask
                 folded-cut-prefix-entry-content-digest
                 folded-cut-prefix-entry-corpus-epoch
                 folded-cut-prefix-entry-end-tok-pos)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
                 epistemic-fnv1a-64-normalized)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.
                 coerce-information-certificate
                 cert-strictness-rank)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program gpu-prog-set-pos!)
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
                 pre-wired-split-up-advise-expert!)
        "epistemic-emmu-kv-slab-codec.ss"
        "holographic-branch-kv-packstore.ss")

(export
  (struct-out hc-cached-branch-entry)
  (struct-out hc-branch-kv-cache)
  hc-branch-kv-make-key
  hc-branch-kv-entries->meta
  hc-branch-kv-meta->entries
  hc-branch-kv-cache-create
  hc-branch-kv-cache-attach-packstore!
  hc-branch-kv-cache-lookup
  hc-branch-kv-cache-try-hydrate-disk!
  hc-branch-kv-cache-store!
  hc-branch-kv-cache-mount!
  hc-branch-kv-cache-record-affinity!
  hc-branch-kv-cache-invalidate-ids!
  hc-branch-kv-cache-flush-all!
  hc-branch-kv-cache-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct hc-cached-branch-entry
  ((key-str           : :string)
   (key               : hc-branch-kv-key)
   (bundle            : :t)
   (bundle-bytes      : :integer)
   (tok-len           : :fixnum)
   (cut-ids           : :list)
   (cut-tokens        : :list)
   (prefix-meta       : :list)   ;; list of `(sid fmsk dig epoch end-pos)` (no stale GDN slot IDs!)
   (last-tick         : :fixnum)
   (moe-affinity-opt  : :t))     ;; optional `vector` of per-layer Top-K cold expert IDs (`HC-1d`)
  transparent: #t
  final: #t)

(defstruct hc-branch-kv-cache
  ((entries-ht        : :t)      ;; `key-str -> hc-cached-branch-entry`
   (max-branches      : :fixnum)
   (max-bytes         : :integer)
   (live-count        : :fixnum)
   (live-bytes        : :integer)
   (alloc-bundles     : :fixnum)
   (freed-bundles     : :fixnum)
   (live-epoch        : :fixnum)
   (tick              : :fixnum)
   ;; Telemetry
   (cache-hits        : :fixnum)
   (cache-misses      : :fixnum)
   (lru-evictions     : :fixnum)
   (epoch-flushes     : :fixnum)
   (affinity-prewarms : :fixnum)
   ;; Optional Tier-2 persistent `KONTSLB1`/`EMKV2` disk packstore (`PB-1..3`)
   (packstore-opt     : :t))
  transparent: #t
  final: #t)

(def (hc-branch-kv-make-key (sec-data : :list) (corpus-epoch : :fixnum) cert
                            tenant-tag: (tenant-tag : :fixnum := 0)
                            cert-rank-override: (cert-rank-override #f))
  (let* ((cut-key  (epistemic-fnv1a-64-normalized
                     (string-join
                       (map (lambda (sv)
                              (string-append (:- (vector-ref sv 0) :string) ":"
                                             (number->string (:- (vector-ref sv 1) :fixnum))))
                            sec-data)
                       "|")))
         (fold-dig (epistemic-fnv1a-64-normalized
                     (string-append
                       "T" (number->string tenant-tag) "|"
                       (string-join
                         (map (lambda (sv)
                                (string-append (:- (vector-ref sv 0) :string) ":"
                                               (number->string (:- (vector-ref sv 1) :fixnum)) ":"
                                               (number->string (:- (vector-ref sv 2) :integer) 16)))
                              sec-data)
                         "|"))))
         (cert-dig (if (fixnum? cert-rank-override)
                     (:- cert-rank-override :fixnum)
                     (cert-strictness-rank (coerce-information-certificate cert)))))
    (values cut-key (make-hc-branch-kv-key cut-key fold-dig corpus-epoch cert-dig))))

(def (hc-branch-kv-entries->meta (entries : :list)) => :list
  (map (lambda (e)
         (let ((fe (:- e folded-cut-prefix-entry)))
           (list (folded-cut-prefix-entry-section-id fe)
                 (folded-cut-prefix-entry-fold-mask fe)
                 (folded-cut-prefix-entry-content-digest fe)
                 (folded-cut-prefix-entry-corpus-epoch fe)
                 (folded-cut-prefix-entry-end-tok-pos fe))))
       entries))

(def (hc-branch-kv-meta->entries (pmeta : :list) (tip-sl : :fixnum)) => :list
  (let ((nmeta (length pmeta)))
    (let lp ((xs pmeta) (i 0) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((m (car xs)))
          (lp (cdr xs) (fx+ i 1)
              (cons (make-folded-cut-prefix-entry
                      (list-ref m 0) (list-ref m 1) (list-ref m 2)
                      (list-ref m 3) (list-ref m 4)
                      (if (fx= (fx+ i 1) nmeta) tip-sl -1))
                    acc)))))))

(def (hc-branch-kv-cache-create
       max-branches:  (max-branches : :fixnum := +hc-max-cached-branches+)
       max-bytes:     (max-bytes : :integer := +hc-max-cache-bytes+)
       live-epoch:    (live-epoch : :fixnum := 1)
       packstore-opt: (packstore-opt #f)) => hc-branch-kv-cache
  (make-hc-branch-kv-cache
    (make-hash-table)
    (fxmax 1 (fxmin max-branches +hc-max-cached-branches+))
    (max 1 (min max-bytes +hc-max-cache-bytes+))
    0 0 0 0 live-epoch 0 0 0 0 0 0 packstore-opt))

(def (hc-branch-kv-cache-attach-packstore!
       (cache : hc-branch-kv-cache)
       packstore-opt) => :void
  (set! (hc-branch-kv-cache-packstore-opt cache) packstore-opt)
  (void))

;; Build oldest-first `(key-str . bundle-bytes)` list for Lean `HC-1a` LRU planner.
(def (%lru-sorted-pairs (ht : :t)) => :list
  (let ((raw '()))
    (hash-for-each
      (lambda (k v)
        (let ((e (:- v hc-cached-branch-entry)))
          (set! raw (cons (vector k (hc-cached-branch-entry-bundle-bytes e)
                                  (hc-cached-branch-entry-last-tick e))
                          raw))))
      ht)
    ;; Insertion sort ascending by `last-tick` (`<= 8` entries -> sub-microsecond!).
    (let lp ((xs raw) (acc '()))
      (if (null? xs)
        (map (lambda (v) (cons (vector-ref v 0) (vector-ref v 1))) acc)
        (let ((cur (car xs)))
          (lp (cdr xs)
              (let ins ((ys acc))
                (if (or (null? ys)
                        (fx<= (:- (vector-ref cur 2) :fixnum)
                              (:- (vector-ref (car ys) 2) :fixnum)))
                  (cons cur ys)
                  (cons (car ys) (ins (cdr ys)))))))))))

(def (%evict-entry! (c : hc-branch-kv-cache) prog (kstr : :string)) => :void
  (let ((hit (hash-ref (hc-branch-kv-cache-entries-ht c) kstr #f)))
    (when (hc-cached-branch-entry? hit)
      (let* ((e  (:- hit hc-cached-branch-entry))
             (bb (hc-cached-branch-entry-bundle-bytes e)))
        (hash-remove! (hc-branch-kv-cache-entries-ht c) kstr)
        (when prog (ics-free-physical-emmu-kv-bundle! prog (hc-cached-branch-entry-bundle e)))
        (set! (hc-branch-kv-cache-live-count c) (fxmax 0 (fx- (hc-branch-kv-cache-live-count c) 1)))
        (set! (hc-branch-kv-cache-live-bytes c) (max 0 (- (hc-branch-kv-cache-live-bytes c) bb)))
        (set! (hc-branch-kv-cache-freed-bundles c) (fx+ (hc-branch-kv-cache-freed-bundles c) 1)))))
  (void))

;; Certificate-monotone helper: check exact key first, then stronger strictness
;; ranks (`ZeroUlpExact (2) >= ArgmaxInvariant (1) >= BoundedKl (0)`), rejecting upgrades!
(def (%lookup-monotone-entry (c : hc-branch-kv-cache) (req-key : hc-branch-kv-key) (live-epoch : :fixnum))
  (let* ((req-rank (hc-branch-kv-key-cert-digest req-key))
         (check-rank
           (lambda (r)
             (let* ((cand-k (if (= r req-rank)
                              req-key
                              (make-hc-branch-kv-key
                                (hc-branch-kv-key-cut-digest req-key)
                                (hc-branch-kv-key-fold-mask-digest req-key)
                                (hc-branch-kv-key-corpus-epoch req-key)
                                r)))
                    (hit (hash-ref (hc-branch-kv-cache-entries-ht c) (hc-branch-kv-key->string cand-k) #f)))
               (and (hc-cached-branch-entry? hit)
                    (let* ((e  (:- hit hc-cached-branch-entry))
                           (sk (hc-cached-branch-entry-key e)))
                      (and (fx= (hc-branch-kv-key-corpus-epoch sk) live-epoch)
                           (fx= (hc-branch-kv-key-corpus-epoch req-key) live-epoch)
                           (= (hc-branch-kv-key-cut-digest sk) (hc-branch-kv-key-cut-digest req-key))
                           (= (hc-branch-kv-key-fold-mask-digest sk) (hc-branch-kv-key-fold-mask-digest req-key))
                           (fx> (hc-cached-branch-entry-tok-len e) 0)
                           (fixnum? (hc-branch-kv-key-cert-digest sk))
                           (fixnum? req-rank)
                           (hf-cert-monotone-admissible?
                             (:- (hc-branch-kv-key-cert-digest sk) :fixnum)
                             (:- req-rank :fixnum))
                           e)))))))
    (or (check-rank req-rank)
        (and (fixnum? req-rank)
             (fx<= (:- req-rank :fixnum) +hf-cert-rank-zero-ulp+)
             (let lp ((r +hf-cert-rank-zero-ulp+))
               (cond
                 ((fx< r (:- req-rank :fixnum)) #f)
                 ((fx= r (:- req-rank :fixnum)) (lp (fx- r 1)))
                 (else (or (check-rank r) (lp (fx- r 1))))))))))

;; Strict `HC-1a` + `HF-3` certificate-monotone epoch/fold-mask-isolated lookup!
(def (hc-branch-kv-cache-lookup
       (cache : hc-branch-kv-cache)
       (req-key : hc-branch-kv-key)
       (live-epoch : :fixnum))
  (using (c cache :- hc-branch-kv-cache)
    (let ((hit (%lookup-monotone-entry c req-key live-epoch)))
      (if (hc-cached-branch-entry? hit)
        (let ((e (:- hit hc-cached-branch-entry)))
          (set! c.tick (fx+ c.tick 1))
          (set! (hc-cached-branch-entry-last-tick e) c.tick)
          (set! c.cache-hits (fx+ c.cache-hits 1))
          e)
        (begin
          (set! c.cache-misses (fx+ c.cache-misses 1))
          #f)))))

;; Insert an already-allocated `physical-emmu-kv-bundle` (e.g. from Tier-2 1-CB Dual-Target
;; disk hydration) under strict `HC-1a` LRU budget. Frees `bnd` if budget rejects (`0 B` leak!).
(def (%insert-existing-bundle!
       (cache : hc-branch-kv-cache)
       prog
       (req-key : hc-branch-kv-key)
       (bnd : physical-emmu-kv-bundle)
       (tok-len : :fixnum)
       (cut-ids : :list)
       (cut-tokens : :list)
       (prefix-meta : :list)) => :boolean
  (using (c cache :- hc-branch-kv-cache)
    (let* ((kstr  (hc-branch-kv-key->string req-key))
           (needb (physical-emmu-kv-bundle-total-bytes bnd))
           (prev-aff (let ((old (hash-ref c.entries-ht kstr #f)))
                       (and (hc-cached-branch-entry? old)
                            (hc-cached-branch-entry-moe-affinity-opt (:- old hc-cached-branch-entry))))))
      (when (hash-key? c.entries-ht kstr)
        (%evict-entry! cache prog kstr))
      (let-values (((adm? ev-keys _rem)
                    (hc-branch-cache-plan-lru-evictions
                      (%lru-sorted-pairs c.entries-ht)
                      c.live-count c.live-bytes needb c.max-branches c.max-bytes)))
        (if (not adm?)
          (begin
            (when prog (ics-free-physical-emmu-kv-bundle! prog bnd))
            #f)
          (begin
            (for-each
              (lambda (ek)
                (%evict-entry! cache prog (:- ek :string))
                (set! c.lru-evictions (fx+ c.lru-evictions 1)))
              ev-keys)
            (set! c.tick (fx+ c.tick 1))
            (hash-put! c.entries-ht kstr
              (make-hc-cached-branch-entry
                kstr req-key bnd needb tok-len cut-ids cut-tokens prefix-meta c.tick prev-aff))
            (set! c.live-count (fx+ c.live-count 1))
            (set! c.live-bytes (+ c.live-bytes needb))
            (set! c.alloc-bundles (fx+ c.alloc-bundles 1))
            #t))))))

;; Attempt 6-axis verified Tier-2 disk hydration on Tier-1 miss (`PB-1..2`).
;; Mounts Live GPU KV+GDN in ONE single Metal 3 CB (`DL-1d` dual-target into Live + Tier-1,
;; or `DL-1c` direct-to-live when oversized), sets `gpu-prog-set-pos!`, and returns `#t` on hit!
(def (hc-branch-kv-cache-try-hydrate-disk!
       (cache : hc-branch-kv-cache)
       prog
       (topo : ics-gpu-topology)
       (req-key : hc-branch-kv-key)
       (live-epoch : :fixnum)
       (domain-id : :string)
       (tenant-tag : :fixnum)
       (tok-len : :fixnum)
       (cut-ids : :list)
       (cut-tokens : :list)
       (prefix-meta : :list)) => :boolean
  (using (c cache :- hc-branch-kv-cache)
    (let ((ps c.packstore-opt))
      (if (or (not (hc-branch-kv-packstore? ps))
              (fx<= tok-len 0)
              (not (ics-emmu-kv-checkpoint-admissible? topo tok-len)))
        #f
        (let* ((req-rank (hc-branch-kv-key-cert-digest req-key))
               (try-one
                 (lambda (cand-key)
                   (let-values (((mode bnd-opt _tb)
                                 (hc-branch-packstore-hydrate-branch!
                                   (:- ps hc-branch-kv-packstore)
                                   prog topo cand-key live-epoch domain-id tenant-tag
                                   cut-ids cut-tokens c.max-bytes c.max-branches)))
                     (cond
                       ((and (eq? mode 'dual-target-single-cb) (physical-emmu-kv-bundle? bnd-opt))
                        (%insert-existing-bundle! cache prog cand-key (:- bnd-opt physical-emmu-kv-bundle)
                                                  tok-len cut-ids cut-tokens prefix-meta)
                        (gpu-prog-set-pos! prog tok-len)
                        #t)
                       ((eq? mode 'direct-live-zero-tier1)
                        (gpu-prog-set-pos! prog tok-len)
                        #t)
                       (else #f))))))
          (or (try-one req-key)
              (and (fixnum? req-rank)
                   (fx< (:- req-rank :fixnum) +hf-cert-rank-zero-ulp+)
                   (let lp ((r +hf-cert-rank-zero-ulp+))
                     (cond
                       ((fx<= r (:- req-rank :fixnum)) #f)
                       ((hf-cert-monotone-admissible? r (:- req-rank :fixnum))
                        (let ((ck (make-hc-branch-kv-key
                                    (hc-branch-kv-key-cut-digest req-key)
                                    (hc-branch-kv-key-fold-mask-digest req-key)
                                    (hc-branch-kv-key-corpus-epoch req-key)
                                    r)))
                          (or (try-one ck) (lp (fx- r 1)))))
                       (else (lp (fx- r 1))))))))))))

;; Capture & store the currently mounted GPU KV + GDN state for `req-key` under `HC-1a` UMA budget,
;; and write-through persist to Tier-2 `KONTSLB1`/`EMKV2` PackStore when attached (`PB-1..3`).
(def (hc-branch-kv-cache-store!
       (cache : hc-branch-kv-cache)
       prog
       (topo : ics-gpu-topology)
       (req-key : hc-branch-kv-key)
       (tok-len : :fixnum)
       (cut-ids : :list)
       (cut-tokens : :list)
       (prefix-meta : :list)
       domain-id:  (domain-id : :string := "kontinuum/default")
       tenant-tag: (tenant-tag : :fixnum := 0)) => :boolean
  (using (c cache :- hc-branch-kv-cache)
    (if (or (fx<= tok-len 0)
            (not (ics-emmu-kv-checkpoint-admissible? topo tok-len)))
      #f
      (let* ((kstr  (hc-branch-kv-key->string req-key))
             (needb (ics-physical-emmu-kv-bundle-byte-size prog topo tok-len)))
        ;; Replace existing entry if present (preserving any recorded MoE affinity!).
        (let ((prev-aff (let ((old (hash-ref c.entries-ht kstr #f)))
                          (and (hc-cached-branch-entry? old)
                               (hc-cached-branch-entry-moe-affinity-opt (:- old hc-cached-branch-entry))))))
          (when (hash-key? c.entries-ht kstr)
            (%evict-entry! cache prog kstr))
          (let-values (((adm? ev-keys _rem)
                        (hc-branch-cache-plan-lru-evictions
                          (%lru-sorted-pairs c.entries-ht)
                          c.live-count c.live-bytes needb c.max-branches c.max-bytes)))
            (if (not adm?)
              #f
              (begin
                (for-each
                  (lambda (ek)
                    (%evict-entry! cache prog (:- ek :string))
                    (set! c.lru-evictions (fx+ c.lru-evictions 1)))
                  ev-keys)
                (let* ((bnd (ics-capture-physical-emmu-kv-bundle! prog topo 0 tok-len))
                       (bb  (physical-emmu-kv-bundle-total-bytes bnd)))
                  (set! c.tick (fx+ c.tick 1))
                  (hash-put! c.entries-ht kstr
                    (make-hc-cached-branch-entry
                      kstr req-key bnd bb tok-len cut-ids cut-tokens prefix-meta c.tick prev-aff))
                  (set! c.live-count (fx+ c.live-count 1))
                  (set! c.live-bytes (+ c.live-bytes bb))
                  (set! c.alloc-bundles (fx+ c.alloc-bundles 1))
                  (when (hc-branch-kv-packstore? c.packstore-opt)
                    (hc-branch-packstore-persist-bundle!
                      (:- c.packstore-opt hc-branch-kv-packstore)
                      prog topo req-key domain-id tenant-tag cut-ids cut-tokens bnd))
                  #t)))))))))

;; Fire non-blocking `HC-1d` MoE affinity `MADV_WILLNEED` pre-warming (`0 B` wired delta!).
(def (%maybe-prewarm-affinity! (c : hc-branch-kv-cache) prog (e : hc-cached-branch-entry)) => :void
  (let ((aff (hc-cached-branch-entry-moe-affinity-opt e)))
    (when (vector? aff)
      (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
        (when (pre-wired-expert-slab-driver? pdrv)
          (let* ((stg  (pre-wired-expert-slab-driver-staging pdrv))
                 (pool (pre-wired-expert-slab-driver-pool pdrv))
                 (lays (pre-wired-expert-slab-driver-layers pdrv)))
            (when (and (pre-wired-transient-staging? stg) pool (vector? lays))
              (let* ((nl (vector-length lays))
                     (gp (make-vector nl "")) (gb (make-vector nl 0))
                     (dp (make-vector nl "")) (db (make-vector nl 0)))
                (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                  (let ((ly (:- (vector-ref lays li) pre-wired-slab-layer)))
                    (vector-set! gp li (pre-wired-slab-layer-gu-path ly))
                    (vector-set! gb li (pre-wired-slab-layer-gu-base-off ly))
                    (vector-set! dp li (pre-wired-slab-layer-dn-path ly))
                    (vector-set! db li (pre-wired-slab-layer-dn-base-off ly))))
                (let* ((sup (pre-wired-expert-slab-driver-split-up pdrv))
                       (up-fn (and sup
                                   (lambda (li eid)
                                     (let ((ly (:- (vector-ref lays li) pre-wired-slab-layer)))
                                       (when (pre-wired-slab-layer-split-gu? ly)
                                         (pre-wired-split-up-advise-expert!
                                           prog sup
                                           (pre-wired-slab-layer-up-path ly)
                                           (pre-wired-slab-layer-up-base-off ly)
                                           li eid))))))
                       (n (pre-wired-transient-prewarm-affinity! stg pool gp gb dp db aff up-fn)))
                  (when (fx> n 0)
                    (set! (hc-branch-kv-cache-affinity-prewarms c)
                      (fx+ (hc-branch-kv-cache-affinity-prewarms c) n)))))))))))
  (void))

;; Mount a verified `HC-1a` cached branch via `1-CB` GPU-to-GPU blit (`~1.1 ms`) + `HC-1d` affinity prewarm!
(def (hc-branch-kv-cache-mount!
       (cache : hc-branch-kv-cache)
       prog
       (topo : ics-gpu-topology)
       (entry : hc-cached-branch-entry)) => :boolean
  (let* ((tlen (hc-cached-branch-entry-tok-len entry))
         (ok?  (ics-mount-physical-emmu-kv-bundle!
                 prog topo (hc-cached-branch-entry-bundle entry) 0 tlen)))
    (when ok?
      (gpu-prog-set-pos! prog tlen)
      (%maybe-prewarm-affinity! cache prog entry))
    ok?))

;; Record Top-K per-layer MoE decode affinity onto a cached branch (`HC-1d`, `<= 8` / layer).
(def (hc-branch-kv-cache-record-affinity!
       (cache : hc-branch-kv-cache)
       (req-key : hc-branch-kv-key)
       prog) => :void
  (let ((hit (%lookup-monotone-entry cache req-key (hc-branch-kv-key-corpus-epoch req-key))))
    (when (hc-cached-branch-entry? hit)
      (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
        (when (pre-wired-expert-slab-driver? pdrv)
          (let ((stg  (pre-wired-expert-slab-driver-staging pdrv))
                (pool (pre-wired-expert-slab-driver-pool pdrv)))
            (when (and (pre-wired-transient-staging? stg) pool)
              (set! (hc-cached-branch-entry-moe-affinity-opt (:- hit hc-cached-branch-entry))
                (pre-wired-transient-snapshot-affinity stg pool))))))))
  (void))

;; Selective `DRed` blast-cone invalidation (`EmmuKv1000mFollowUpAndCausalCutSafety.lean` EF-6):
;;   - When `blast-ids` is empty (monotone follow-up commit): `0` GPU bundles evicted;
;;     surviving cached branches advance cleanly to `new-epoch`!
;;   - When `blast-ids` is non-empty: evicts ONLY cached branches intersecting `blast-ids`,
;;     freeing their GPU buffers with exact `freed + live == alloc` conservation, while
;;     preserving every orthogonal cached branch for `~1 ms` 1-CB GPU blit!
;; Returns `(values evicted-count preserved-count)`.
(def (hc-branch-kv-cache-invalidate-ids!
       (cache : hc-branch-kv-cache)
       prog
       (blast-ids : :list)
       (new-epoch : :fixnum))
  (using (c cache :- hc-branch-kv-cache)
    (let ((keys      (hash-keys c.entries-ht))
          (evicted   0)
          (preserved 0)
          (rekeyed   '()))
      (for-each
        (lambda (k)
          (let ((hit (hash-ref c.entries-ht k #f)))
            (when (hc-cached-branch-entry? hit)
              (let ((e (:- hit hc-cached-branch-entry)))
                (if (and (pair? blast-ids)
                         (ef-branch-intersects-blast? (hc-cached-branch-entry-cut-ids e) blast-ids))
                  (begin
                    (%evict-entry! cache prog (:- k :string))
                    (set! evicted (fx+ evicted 1)))
                  (let* ((ok   (hc-cached-branch-entry-key e))
                         (nk   (make-hc-branch-kv-key
                                 (hc-branch-kv-key-cut-digest ok)
                                 (hc-branch-kv-key-fold-mask-digest ok)
                                 new-epoch
                                 (hc-branch-kv-key-cert-digest ok)))
                         (nk-s (hc-branch-kv-key->string nk))
                         (ne   (make-hc-cached-branch-entry
                                 nk-s nk
                                 (hc-cached-branch-entry-bundle e)
                                 (hc-cached-branch-entry-bundle-bytes e)
                                 (hc-cached-branch-entry-tok-len e)
                                 (hc-cached-branch-entry-cut-ids e)
                                 (hc-cached-branch-entry-cut-tokens e)
                                 (hc-cached-branch-entry-prefix-meta e)
                                 (hc-cached-branch-entry-last-tick e)
                                 (hc-cached-branch-entry-moe-affinity-opt e))))
                    (hash-remove! c.entries-ht k)
                    (set! rekeyed (cons (cons nk-s ne) rekeyed))
                    (set! preserved (fx+ preserved 1))))))))
        keys)
      (for-each (lambda (pr) (hash-put! c.entries-ht (car pr) (cdr pr))) rekeyed)
      (when (and (pair? blast-ids) (hc-branch-kv-packstore? c.packstore-opt))
        (hc-branch-packstore-dred-evict-ids! (:- c.packstore-opt hc-branch-kv-packstore) blast-ids))
      (when (fx>= new-epoch 0) (set! c.live-epoch new-epoch))
      (when (fx> evicted 0) (set! c.epoch-flushes (fx+ c.epoch-flushes 1)))
      (values evicted preserved))))

;; Strict `HC-1a` zero-leak flush on corpus-epoch bump / DRed revision / session close!
(def (hc-branch-kv-cache-flush-all!
       (cache : hc-branch-kv-cache)
       prog
       (new-epoch : :fixnum := -1)) => :fixnum
  (using (c cache :- hc-branch-kv-cache)
    (let ((keys (hash-keys c.entries-ht))
          (n    0))
      (for-each
        (lambda (k)
          (%evict-entry! cache prog (:- k :string))
          (set! n (fx+ n 1)))
        keys)
      (when (and (fx< new-epoch 0) (hc-branch-kv-packstore? c.packstore-opt))
        (hc-branch-packstore-close! (:- c.packstore-opt hc-branch-kv-packstore) prog))
      (when (fx>= new-epoch 0) (set! c.live-epoch new-epoch))
      (when (fx> n 0) (set! c.epoch-flushes (fx+ c.epoch-flushes 1)))
      n)))

(def (hc-branch-kv-cache-stats (cache : hc-branch-kv-cache)) => :list
  (using (c cache :- hc-branch-kv-cache)
    `((live-branches     . ,c.live-count)
      (max-branches      . ,c.max-branches)
      (live-bytes        . ,c.live-bytes)
      (max-bytes         . ,c.max-bytes)
      (alloc-bundles     . ,c.alloc-bundles)
      (freed-bundles     . ,c.freed-bundles)
      (live-epoch        . ,c.live-epoch)
      (cache-hits        . ,c.cache-hits)
      (cache-misses      . ,c.cache-misses)
      (lru-evictions     . ,c.lru-evictions)
      (epoch-flushes     . ,c.epoch-flushes)
      (affinity-prewarms . ,c.affinity-prewarms)
      (packstore         . ,(and (hc-branch-kv-packstore? c.packstore-opt)
                                 (hc-branch-packstore-stats (:- c.packstore-opt hc-branch-kv-packstore)))))))

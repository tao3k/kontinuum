;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/topic-sediment-premount
;;;
;;; Cross-Session Signed Topic-Sediment Cut-Footprint Recording, Pre-Mount
;;; Candidate Extraction, and Zero-Eviction 3-Tensor (`gate + up + down`)
;;; `MADV_WILLNEED` Cold Pre-Advising (`HF-4`).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw file I/O,
;;; ZERO model hardcodes, `0` evictions, `0 B` extra wired RAM.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-headroom-safe-fill-cap)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        "device-program.ss"
        (only-in "epistemic-collapse-moe-fastpath.ss"
                 ect-moe-premount-target-fill-cap
                 ect-moe-inram-aware-premount-fill-cap
                 ect-moe-demand-backed-premount-reclaim-cap)
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "pre-wired-split-moe-ops.ss"
        "expert-overlay-loader.ss"
        "topic-sediment-store.ss"
        "lineage-expert-hot-reloader.ss")

(export
  topic-sediment-headroom-safe-fill-cap
  topic-sediment-demand-backed-reclaim-cap
  topic-sediment-collect-defeated-footprints
  topic-sediment-record-cut-footprint!
  topic-sediment-extract-premount-candidates
  topic-sediment-advise-premount-3tensor!
  TopicSedimentPreMountHelper.)

(declare (block) (standard-bindings) (extended-bindings))

;; Live UMA-headroom-safe pre-mount dynamic fill cap per layer locking `dSwapouts = 0`
;; on tight 32 GiB UMA while unlocking full in-RAM budgeted Tier-1 hydration (Lean 4 `DHT-4`).
(def (topic-sediment-headroom-safe-fill-cap
       (drv : pre-wired-expert-slab-driver)
       (default-cap : :fixnum)
       (floor-mib-opt #f)) => :fixnum
  (let* ((lays (pre-wired-expert-slab-driver-layers drv))
         (nl   (vector-length lays)))
    (if (or (fx<= nl 0) (fx<= default-cap 0))
      0
      (let* ((lay0 (:- (vector-ref lays 0) pre-wired-slab-layer))
             (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
             (cap  (pre-wired-pool-state-cap-per-layer pool))
             (ne   (pre-wired-pool-state-n-experts pool))
             (sb   (+ (pre-wired-slab-layer-gu-stride lay0)
                      (pre-wired-slab-layer-up-stride lay0)
                      (pre-wired-slab-layer-dn-stride lay0)))
             (dkv-mib (:- (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576) :fixnum))
             (tgt-cap (ect-moe-premount-target-fill-cap default-cap cap nl ne sb dkv-mib))
             (tel  (host-os-detailed-memory-telemetry))
             (av   (host-memory-telemetry-effective-avail-mib tel))
             (prs  (host-memory-telemetry-kernel-pressure-level tel))
             (swp  (host-memory-telemetry-swapout-pages-per-s tel)))
        (ect-moe-inram-aware-premount-fill-cap
          av prs swp nl ne sb tgt-cap dkv-mib floor-mib-opt)))))

;; Extract per-layer retracted expert candidates belonging to `shadowed-ids ∪ external-defeats`
;; from `lineage-expert-reloader`'s footprint table so `:gerbil-ascent` receives real retracted facts!
(def (topic-sediment-collect-defeated-footprints
       (rel : lineage-expert-reloader)
       (ten-h : :integer)
       (corpus-epoch : :fixnum)
       (active-branch : :fixnum)
       (shadowed-ids : :list)
       (external-defeats : :list)
       (max-k : :fixnum))
  (let ((ids (append shadowed-ids external-defeats)))
    (if (or (null? ids) (fx<= max-k 0))
      #f
      (let* ((ht  (lineage-expert-reloader-footprint-ht rel))
             (nl  (lineage-expert-reloader-n-layers rel))
             (ne  (lineage-expert-reloader-n-experts rel))
             (pre (string-append (number->string ten-h) ":" (number->string corpus-epoch) ":" (number->string active-branch) ":SEC:"))
             (ents '()))
        (for-each
          (lambda (sid)
            (when (string? sid)
              (let ((e (hash-ref ht (string-append pre (:- sid :string)) #f)))
                (when (lineage-footprint-entry? e)
                  (set! ents (cons (:- e lineage-footprint-entry) ents))))))
          ids)
        (if (null? ents)
          #f
          (let ((out (make-vector nl '()))
                (scv (make-s32vector ne 0)))
            (do ((li 0 (fx+ li 1))) ((fx>= li nl) out)
              (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne)) (s32vector-set! scv ei 0))
              (for-each
                (lambda (e)
                  (let ((lv (:- (vector-ref (lineage-footprint-entry-layer-scores e) li) :s32vector)))
                    (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
                      (let ((raw (s32vector-ref lv ei)))
                        (when (fx> raw 0)
                          (s32vector-set! scv ei (fxmin 65535 (fx+ (s32vector-ref scv ei) raw))))))))
                ents)
              (vector-set! out li (expert-extract-top-candidates scv ne 1 max-k)))))))))

;; Record a committed causal-cut turn's per-layer MoE expert footprint into
;; `entries-ht` keyed by `(ten-h, slot-id, corpus-epoch, plan-digest)`.
;; Strictly fenced on tenant, epoch, and rectification tombstones so
;; `topic-lifecycle-save-sediment!` persists real per-cut footprints across restarts!
(def (topic-sediment-record-cut-footprint!
       entries-ht
       rect-st-opt
       (ten-h : :integer)
       (slot-id : :fixnum)
       (corpus-epoch : :fixnum)
       (plan-digest : :integer)
       (turn-clock : :fixnum)
       (accum-vec : :vector)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (sed-cfg : nd13-sediment-config)) => :boolean
  (if (or (= plan-digest 0)
          (fx<= n-layers 0)
          (fx<= n-experts 0)
          (topic-rectification-tombstoned? rect-st-opt ten-h slot-id corpus-epoch plan-digest))
    #f
    (let* ((key (topic-sediment-key ten-h slot-id corpus-epoch plan-digest))
           (cur (hash-ref entries-ht key #f))
           (ent (if (topic-footprint-entry? cur)
                  (:- cur topic-footprint-entry)
                  (let ((fresh (make-topic-footprint-entry
                                 ten-h slot-id corpus-epoch plan-digest
                                 (list plan-digest) 0 turn-clock
                                 (topic-sediment-make-layer-vecs n-layers n-experts)
                                 (if (topic-rectification-state? rect-st-opt)
                                   (topic-rectification-state-rect-epoch
                                     (:- rect-st-opt topic-rectification-state))
                                   1)
                                 (fx+ turn-clock (nd13-sediment-config-max-age-turns sed-cfg)))))
                    (hash-put! entries-ht key fresh)
                    fresh)))
           (dst (topic-footprint-entry-layer-scores ent))
           (any? #f))
      (do ((li 0 (fx+ li 1))) ((fx>= li n-layers))
        (when (fx< li (vector-length accum-vec))
          (let ((src-v (:- (vector-ref accum-vec li) :s32vector))
                (dst-v (:- (vector-ref dst li) :s32vector)))
            (do ((ei 0 (fx+ ei 1))) ((fx>= ei n-experts))
              (let ((c (s32vector-ref src-v ei)))
                (when (fx> c 0)
                  (set! any? #t)
                  (let* ((prev (s32vector-ref dst-v ei))
                         (nxt  (fxmin 65535 (fx+ prev (fxmax 2 (fx* c 4))))))
                    (s32vector-set! dst-v ei nxt))))))))
      (when any?
        (set! (topic-footprint-entry-turns-recorded ent)
          (fx+ (topic-footprint-entry-turns-recorded ent) 1))
        (set! (topic-footprint-entry-last-seen-turn ent) turn-clock)
        (set! (topic-footprint-entry-valid-until-turn ent)
          (fx+ turn-clock (nd13-sediment-config-max-age-turns sed-cfg))))
      any?)))

;; Extract per-layer top-K pre-mount candidate experts from hydrated
;; cross-session `entries-ht` when in-memory session strata are empty!
;; Strictly fenced on `(ten-h, slot-id, corpus-epoch)` and anti-zombie tombstones.
;; Prefers exact `plan-digest` match; falls back to aggregated same-tenant/epoch
;; non-tombstoned hydrated entries.
;; Returns `(values cands-vec-or-#f matched-count)`.
(def (topic-sediment-extract-premount-candidates
       entries-ht
       rect-st-opt
       (ten-h : :integer)
       (slot-id : :fixnum)
       (corpus-epoch : :fixnum)
       (plan-digest : :integer)
       (turn-clock : :fixnum)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (max-k : :fixnum)
       (sed-cfg : nd13-sediment-config))
  (if (or (fx<= max-k 0) (fx<= n-layers 0) (fx<= n-experts 0) (fx<= (hash-length entries-ht) 0))
    (values #f 0)
    (let* ((ma  (nd13-sediment-config-max-age-turns sed-cfg))
           (hl  (nd13-sediment-config-decay-half-life-turns sed-cfg))
           (mds (nd13-sediment-config-min-decayed-score sed-cfg))
           (entry-ok?
             (lambda (e)
               (let* ((th (topic-footprint-entry-topic-hash e))
                      (ls (topic-footprint-entry-last-seen-turn e))
                      (age (if (fx>= turn-clock ls) (fx- turn-clock ls) 0)))
                 (and (= (topic-footprint-entry-tenant-hash e) ten-h)
                      (fx= (topic-footprint-entry-slot-id e) slot-id)
                      (fx= (topic-footprint-entry-corpus-epoch e) corpus-epoch)
                      (not (topic-rectification-tombstoned? rect-st-opt ten-h slot-id corpus-epoch th))
                      (let ((pk (topic-sediment-entry-decayed-peak e age hl ma n-layers n-experts)))
                        (not (nd13-topic-entry-expired? turn-clock ls ma pk mds)))))))
           (exact-raw (and (not (= plan-digest 0))
                           (hash-ref entries-ht (topic-sediment-key ten-h slot-id corpus-epoch plan-digest) #f)))
           (chosen
             (if (and (topic-footprint-entry? exact-raw)
                      (entry-ok? (:- exact-raw topic-footprint-entry)))
               (list (:- exact-raw topic-footprint-entry))
               (let ((acc '()))
                 (hash-for-each
                   (lambda (_k v)
                     (when (and (topic-footprint-entry? v) (entry-ok? (:- v topic-footprint-entry)))
                       (set! acc (cons (:- v topic-footprint-entry) acc))))
                   entries-ht)
                 acc))))
      (if (null? chosen)
        (values #f 0)
        (let ((out (make-vector n-layers '()))
              (scv (make-s32vector n-experts 0))
              (hit-layers 0))
          (do ((li 0 (fx+ li 1))) ((fx>= li n-layers))
            (do ((ei 0 (fx+ ei 1))) ((fx>= ei n-experts)) (s32vector-set! scv ei 0))
            (for-each
              (lambda (ent)
                (let* ((lv (:- (vector-ref (topic-footprint-entry-layer-scores ent) li) :s32vector)))
                  (do ((ei 0 (fx+ ei 1))) ((fx>= ei n-experts))
                    (let ((raw (s32vector-ref lv ei)))
                      (when (fx> raw 0)
                        (s32vector-set! scv ei (fxmin 65535 (fx+ (s32vector-ref scv ei) raw))))))))
              chosen)
            (let ((top (expert-extract-top-candidates scv n-experts 1 max-k)))
              (when (pair? top) (set! hit-layers (fx+ hit-layers 1)))
              (vector-set! out li top)))
          (if (fx> hit-layers 0)
            (values out (length chosen))
            (values #f 0)))))))

;; Demand-backed zero-hole pre-mount reclaim cap (Lean 4 `DHT-6`):
;; bounds per-layer ASCENT unbinds strictly by actual non-resident incoming demand
;; minus available free dynamic slots (while never blocking explicit defeated footprints).
(def (topic-sediment-demand-backed-reclaim-cap
       (drv : pre-wired-expert-slab-driver)
       (n-layers : :fixnum)
       (max-rec : :fixnum)
       (min-free : :fixnum)
       cands-vec-opt
       ret-vec-opt) => :fixnum
  (if (or (fx<= max-rec 0) (fx<= n-layers 0))
    0
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
           (e2sv (pre-wired-pool-state-e2s-vec pool))
           (inc-need 0)
           (def-need 0))
      (do ((li 0 (fx+ li 1))) ((fx>= li n-layers))
        (let ((e2s (:- (vector-ref e2sv li) :s32vector)))
          (when (and (vector? cands-vec-opt) (fx< li (vector-length cands-vec-opt)))
            (let ((cnt 0))
              (for-each
                (lambda (it)
                  (let ((eid (if (pair? it) (:- (car it) :fixnum) (:- it :fixnum))))
                    (when (and (fx>= eid 0) (fx< eid (s32vector-length e2s))
                               (fx< (s32vector-ref e2s eid) 0))
                      (set! cnt (fx+ cnt 1)))))
                (:- (vector-ref cands-vec-opt li) :list))
              (when (fx> cnt inc-need) (set! inc-need cnt))))
          (when (and (vector? ret-vec-opt) (fx< li (vector-length ret-vec-opt)))
            (let ((cnt 0))
              (for-each
                (lambda (it)
                  (let ((eid (if (pair? it) (:- (car it) :fixnum) (:- it :fixnum))))
                    (when (and (fx>= eid 0) (fx< eid (s32vector-length e2s))
                               (fx>= (s32vector-ref e2s eid) 0))
                      (set! cnt (fx+ cnt 1)))))
                (:- (vector-ref ret-vec-opt li) :list))
              (when (fx> cnt def-need) (set! def-need cnt))))))
      (ect-moe-demand-backed-premount-reclaim-cap max-rec min-free inc-need def-need))))

;; Issue non-blocking 3-tensor (`gate + up + down`) `MADV_WILLNEED` advisory
;; for pre-mount candidate experts (`0` evictions, `0 B` extra wired RAM!).
(def (topic-sediment-advise-premount-3tensor!
       (drv : pre-wired-expert-slab-driver)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (cands-vec : :vector)
       (max-per-layer : :fixnum)) => :fixnum
  (if (or (fx<= max-per-layer 0) (fx<= n-layers 0) (fx<= n-experts 0))
    0
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
           (lays (pre-wired-expert-slab-driver-layers drv))
           (sup  (pre-wired-expert-slab-driver-split-up drv))
           (tot  0))
      (do ((li 0 (fx+ li 1))) ((fx>= li n-layers) tot)
        (when (fx< li (vector-length cands-vec))
          (let* ((lay   (:- (vector-ref lays li) pre-wired-slab-layer))
                 (gs    (pre-wired-slab-layer-gu-stride lay))
                 (ds    (pre-wired-slab-layer-dn-stride lay))
                 (sp?   (and sup (pre-wired-slab-layer-split-gu? lay)))
                 (cands (:- (vector-ref cands-vec li) :list))
                 (k     0))
            (let lp ((xs cands))
              (when (and (pair? xs) (fx< k max-per-layer))
                (let ((eid (if (pair? (car xs)) (:- (caar xs) :fixnum) (:- (car xs) :fixnum))))
                  (when (and (fx>= eid 0) (fx< eid n-experts))
                    (let ((gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                          (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                      (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                      (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                      (when sp?
                        (pre-wired-split-up-advise-expert!
                          prog sup
                          (pre-wired-slab-layer-up-path lay)
                          (pre-wired-slab-layer-up-base-off lay)
                          li eid))
                      (set! tot (fx+ tot (if sp? 3 2)))
                      (set! k (fx+ k 1))
                      (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                        (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1)))))
                (lp (cdr xs))))))))))

(.def TopicSedimentPreMountHelper.
  feature-name:                'cross-session-sediment-premount-warming
  implementation-name:         'zero-eviction-free-fill-and-3tensor-madv-willneed
  record-cut-footprint!:       topic-sediment-record-cut-footprint!
  extract-premount-candidates: topic-sediment-extract-premount-candidates
  advise-premount-3tensor!:    topic-sediment-advise-premount-3tensor!)

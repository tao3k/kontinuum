;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
;;;
;;; POO-Extensible UMA-Headroom-Adaptive MoE Residency, `L -> L+1` Co-Router
;;; Cold-to-Warm Expert Hot-Reload Actuator & Single-CB Metal 3 GPU-Resident
;;; Indirect Expert-Slab Dispatch Engine (`RUNTIME_IMPORTS_SERVER=0`, zero C/FFI).

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b! pack-gpu-barrier-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-tape-concurrent?
                 dag-compile-segmented-concurrent-tape!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-available-ram-bytes host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-swapout-pages-per-s host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-file-size)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile
                 host-uma-probe-gguf-header-moe
                 host-uma-probe-gguf-weight-profile
                 host-uma-weight-profile-active-working-set-mib)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 PreWiredExpertSlabPoolPolicy. pre-wired-pool-state pre-wired-pool-state? pre-wired-pool-ceil-mib
                 pre-wired-pool-lookup-slot pre-wired-pool-corouter-observe! pre-wired-pool-corouter-predict)
        (only-in :tao3k/kontinuum/std/lease/holographic-residency-corouting
                 hr-b1-mass-floor-q16 hr-clamp-floor-q16 hr-default-k-min)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 +single-cb-max-batch+ uma-expert-slab-regime-decision uma-expert-slab-calm-headroom?
                 uma-expert-slab-prefetch-admissible? uma-expert-slab-adaptive-budget uma-expert-slab-burst-factor
                 single-cb-speculation-admissible? single-cb-batch-admissible? bounded-kl-b1-effective-floor-q16
                 bounded-kl-effective-k-min single-cb-row-floor-q16 single-cb-preseed-slot-count
                 single-cb-select-mode single-cb-mode-a-outcome single-cb-mode-b-block-outcome current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-single-cb-b1-cert-admissible? live-single-cb-mode-a-cert-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 ics-bkl-mode-b-max-layer-misses)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy
                 WavefrontGroupedGemmPolicy. wavefront-mode-a-batch-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?
                 wavefront-inram-effective-union-cap-pct
                 wavefront-inram-mi-preserving-union-cap-pct)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-surge-dflash-policy
                 esd-fused-surge-single-cb-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/surge-wave-union-dag-policy
                 swu-coalesced-spec-floor-q16
                 swu-surge-spec-union-cap
                 swu-surge-lmhead-tail-fuse-admissible?
                 swu-surge-concurrent-dag-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-q2-dual-tier-policy
                 eqd-dual-tier-spec-union-cap
                 eqd-surge-coalesced-root-floor-q16)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec) (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-bkl-single-cb-min-cap-pct)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-single-cb-superblock-layers wave-gov-single-cb-max-layer-misses)
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 ExpertSlabHotReloadDefaultSpec.
                 MoeHeadroomOverclockPolicy.
                 headroom-overclock-desc-hot-experts-mib
                 headroom-overclock-desc-lookahead-ring-mib)
        "device-program.ss" "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss" "wavefront-residency-algebra.ss" "expert-slab-coalesced-ind.ss")

(export
  current-single-cb-superblock-layers
  current-fused-ind-live-h-mbits
  current-fused-ind-miss-promote-hook
  ExpertSlabHotReloadPolicy.
  (struct-out expert-slab-hot-reload-state) (struct-out expert-slab-ind-table)
  create-expert-slab-hot-reload-state expert-slab-select-residency-regime
  expert-slab-compute-adaptive-pool-config expert-slab-hot-reload-begin-wave!
  expert-slab-hot-reload-step! expert-slab-trigger-context-hot-reload!
  expert-slab-hot-reload-stats expert-slab-ind-create! expert-slab-ind-preseed-pool!
  expert-slab-ind-sync-unbind! expert-slab-ind-sync-bind! expert-slab-ind-sync-bind-u64!
  expert-slab-ind-sync-bind-surge-u64! expert-slab-ind-sync-unbind-eid!
  expert-slab-ind-attach-t2-ring! expert-slab-ind-t2-unbind-slot! expert-slab-ind-t2-bind-slot!
  expert-slab-ind-set-surge-cap-extra!
  expert-slab-ind-set-q2-surge-cap-extra!
  expert-slab-ind-run-superblock!
  expert-slab-ind-try-submit! expert-slab-ind-try-submit-b1! expert-slab-b1-safe-floor-q16
  expert-slab-ind-close! expert-slab-ind-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def current-single-cb-superblock-layers (make-parameter #f))

;; Open POO policy prototype backed by validated L1 `json-proto` defaults
;; (`profiles/inference/specs/expert-slab-hot-reload-default.json`) with ZERO
;; hardcoded model-size or `5 GiB` ceilings.
(.def (ExpertSlabHotReloadPolicy. @ [ExpertSlabHotReloadDefaultSpec.]))

(defstruct expert-slab-hot-reload-state
  ((n-layers : :fixnum) (policy : :t) (prev-top1 : :fixnum) (advised-by-layer : :vector)
   (wave-counter : :fixnum) (prefetch-ok? : :boolean) (corouter-obs : :fixnum)
   (advise-calls : :fixnum) (advise-experts : :fixnum) (advise-hits : :fixnum)
   (advise-skips : :fixnum) (context-triggers : :fixnum) (advised-seen-u8 : :u8vector))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-hot-reload-state)

(def (create-expert-slab-hot-reload-state
       (n-layers : :fixnum)
       policy: (policy : :t := ExpertSlabHotReloadPolicy.)) => expert-slab-hot-reload-state
  (let ((nl (fxmax 0 n-layers)))
    (make-expert-slab-hot-reload-state
      nl policy -1 (make-vector (fxmax 1 nl) '())
      0 #t 0 0 0 0 0 0 (make-u8vector (fx* (fxmax 1 nl) 256) 0))))

(def (%live-host-uma-snapshot)
  (let* ((tel  (host-os-detailed-memory-telemetry))
         (eff  (host-memory-telemetry-effective-avail-mib tel))
         (avmb (if (fx> eff 0)
                 eff
                 (let ((ab (host-hw-available-ram-bytes)))
                   (if (and (integer? ab) (> ab 0)) (:- (quotient ab 1048576) :fixnum) 0))))
         (swps (host-memory-telemetry-swapout-pages-per-s tel))
         (prs  (host-memory-telemetry-kernel-pressure-level tel))
         (tram (host-memory-telemetry-total-ram-mib tel)))
    (values avmb swps prs tram)))

(def (%file-mib (path : :string)) => :fixnum
  (if (and (string? path) (fx> (string-length path) 0) (host-storage-file-exists? path))
    (let ((sz (host-storage-file-size path)))
      (if (and (integer? sz) (> sz 0))
        (:- (quotient (+ sz 1048575) 1048576) :fixnum)
        0))
    0))

;; Dual-Regime UMA-Headroom-Adaptive Residency Selector (ZERO 5 GiB hardcode!):
(def (expert-slab-select-residency-regime
       mode
       (gguf-path : :string)
       (kv-scratch-mib : :fixnum := 640)
       policy: (policy : :t := ExpertSlabHotReloadPolicy.)) => :symbol
  (let-values (((_arch ec eu) (host-uma-probe-gguf-header-moe gguf-path)))
    (let ((moe? (and (fx>= ec 2) (fx>= eu 1) (fx< eu ec))))
      (if (or (not moe?) (not mode) (eq? mode 'off) (eq? mode 'monolithic)
              (eq? mode 'sliced) (eq? mode 'law31)
              (eq? mode 'pool) (eq? mode 'law32) (eq? mode 'on) (eq? mode #t))
        (uma-expert-slab-regime-decision moe? mode 0 kv-scratch-mib 0 0 0 3072)
        (let ((fmib (%file-mib gguf-path)))
          (let-values (((avmb swps prs tram) (%live-host-uma-snapshot)))
            (let* ((pct    (fxquotient (fx* (fxmax 0 tram) 5) 100))
                   (um-mrg (if (fx>= tram 12288) (fxmin 2048 (fxmax 512 pct)) pct))
                   (pol-m  (fxmax 0 (:- (.@ policy mono-safety-margin-mib) :fixnum))))
              (uma-expert-slab-regime-decision
                moe? mode fmib kv-scratch-mib avmb swps prs (fxmax pol-m um-mrg)))))))))

;; Dynamically compute `(values budget-mib pool-policy)` for `pre-wired-expert-slab-driver`
;; from live host UMA headroom (`effective-avail-mib`, `swapout-pages-per-s`, `pressure`):
;; ZERO hardcoded 5 GiB or `4*K` ceiling!
(def (expert-slab-compute-adaptive-pool-config
       (gpath : :string)
       (nl : :fixnum)
       (E : :fixnum)
       (K : :fixnum)
       (sbyte : :integer)
       (dkvmib : :fixnum)
       explicit-cap: (exp-cap : :t := #f)
       policy: (policy : :t := ExpertSlabHotReloadPolicy.))
  (let* ((wprof   (host-uma-probe-gguf-weight-profile
                    gpath 640 read-only-mmap?: #t per-expert-sliced-gpu?: #t))
         (min-k   (fx+ dkvmib (fx+ 1 (:- (pre-wired-pool-ceil-mib (* nl K sbyte)) :fixnum))))
         (um2a-fl (fxmax min-k (host-uma-weight-profile-active-working-set-mib wprof)))
         (full-m  (fx+ dkvmib (:- (pre-wired-pool-ceil-mib (* nl E sbyte)) :fixnum)))
         (margin  (fxmax 0 (:- (.@ policy pool-safety-margin-mib) :fixnum)))
         (pf-k    (fxmax 1 (:- (.@ policy lookahead-prefetch-k) :fixnum))))
    (let-values (((avmb swps prs _tram) (%live-host-uma-snapshot)))
      (let* ((calm?   (uma-expert-slab-calm-headroom? avmb swps prs margin))
             (usable  (if calm? (fx- avmb (fxmax 4096 margin)) um2a-fl))
             (cap-req (if (and (fixnum? exp-cap) (fx> exp-cap 0))
                        (fx+ dkvmib (:- (pre-wired-pool-ceil-mib (* nl exp-cap sbyte)) :fixnum))
                        0))
             (oc-ext  (if (and calm? (fx> usable um2a-fl))
                        (let ((desc (.call MoeHeadroomOverclockPolicy. .allocate usable um2a-fl)))
                          (fx+ (headroom-overclock-desc-hot-experts-mib desc)
                               (headroom-overclock-desc-lookahead-ring-mib desc)))
                        0))
             (budget  (uma-expert-slab-adaptive-budget
                        um2a-fl full-m avmb swps prs margin oc-ext cap-req))
             (burst   (uma-expert-slab-burst-factor budget um2a-fl cap-req E K))
             (ppol    (if (and (fx= burst 4) (fx= pf-k 4))
                        PreWiredExpertSlabPoolPolicy.
                        (.+ PreWiredExpertSlabPoolPolicy.
                            (.o max-burst-factor:    burst
                                corouter-prefetch-k: pf-k)))))
        (values budget ppol)))))

;; Zero-subprocess wave-begin hook (`0.000 ms` critical-path cost!):
;; UMA telemetry is refreshed lazily ONLY when an un-advised cold expert actually
;; requests `MADV_WILLNEED` (never stalling the decode hot path every 16 tokens!).
(def (expert-slab-hot-reload-begin-wave! (st : expert-slab-hot-reload-state)) => :void
  (set! (expert-slab-hot-reload-state-prev-top1 st) -1)
  (set! (expert-slab-hot-reload-state-wave-counter st)
    (fx+ (expert-slab-hot-reload-state-wave-counter st) 1))
  (void))

(def (%refresh-prefetch-uma-if-due! (st : expert-slab-hot-reload-state)) => :boolean
  ;; Never spawn `vm_stat`/`sysctl` subprocesses (~27.5 ms) on the decode hot path;
  ;; UMA headroom is already refreshed at turn/context-trigger boundaries!
  (expert-slab-hot-reload-state-prefetch-ok? st))

;; Overlapped `L -> L+1` Co-Router Hot-Reload step invoked after `CB C_L` submission.
(def (expert-slab-hot-reload-step!
       (st : expert-slab-hot-reload-state) prog (pool : pre-wired-pool-state)
       (lays : :vector) (li : :fixnum) (cur-eids : :list)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure)) => :void
  (let ((nl   (vector-length lays))
        (admv (expert-slab-hot-reload-state-advised-by-layer st))
        (ptop (expert-slab-hot-reload-state-prev-top1 st)))
    (when (and (fx>= li 0) (fx< li (vector-length admv)))
      (let ((prev-adv (vector-ref admv li)))
        (when (pair? prev-adv)
          (vector-set! admv li '())
          (for-each
            (lambda (eid)
              (when (memv eid prev-adv)
                (set! (expert-slab-hot-reload-state-advise-hits st)
                  (fx+ (expert-slab-hot-reload-state-advise-hits st) 1))))
            cur-eids))))
    (when (and (fx> li 0) (fx>= ptop 0) (pair? cur-eids))
      (pre-wired-pool-corouter-observe! pool (fx- li 1) ptop cur-eids)
      (set! (expert-slab-hot-reload-state-corouter-obs st)
        (fx+ (expert-slab-hot-reload-state-corouter-obs st) 1)))
    (if (pair? cur-eids)
      (let ((top1 (:- (car cur-eids) :fixnum)) (nxt (fx+ li 1)))
        (set! (expert-slab-hot-reload-state-prev-top1 st) top1)
        (when (fx< nxt nl)
          (let ((preds (pre-wired-pool-corouter-predict pool li top1)))
            (when (pair? preds)
              (if (not (%refresh-prefetch-uma-if-due! st))
                (set! (expert-slab-hot-reload-state-advise-skips st)
                  (fx+ (expert-slab-hot-reload-state-advise-skips st) (length preds)))
                (let* ((seen (expert-slab-hot-reload-state-advised-seen-u8 st))
                       (unseen (let lp ((r preds) (a '()))
                                 (if (null? r) (reverse a)
                                   (let* ((eid (car r)) (sidx (fx+ (fx* nxt 256) (fxand eid 255))))
                                     (lp (cdr r) (if (and (fx>= eid 0) (fx< sidx (u8vector-length seen)) (fx= (u8vector-ref seen sidx) 0))
                                                   (cons eid a) a)))))))
                  (when (pair? unseen)
                    (let* ((nlay (vector-ref lays nxt))
                           (gp   (lay-gu-path-fn nlay)) (gb (lay-gu-off-fn nlay)) (gs (lay-gu-stride-fn nlay))
                           (dp   (lay-dn-path-fn nlay)) (db (lay-dn-off-fn nlay)) (ds (lay-dn-stride-fn nlay)))
                      (when (fx< nxt (vector-length admv)) (vector-set! admv nxt unseen))
                      (for-each
                        (lambda (eid)
                          (let ((sidx (fx+ (fx* nxt 256) (fxand eid 255))))
                            (u8vector-set! seen sidx 1)
                            (gpu-prog-advise-file-range! prog gp (+ gb (* eid gs)) gs)
                            (gpu-prog-advise-file-range! prog dp (+ db (* eid ds)) ds)
                            (set! (expert-slab-hot-reload-state-advise-calls st)
                              (fx+ (expert-slab-hot-reload-state-advise-calls st) 2))
                            (set! (expert-slab-hot-reload-state-advise-experts st)
                              (fx+ (expert-slab-hot-reload-state-advise-experts st) 1))))
                        unseen)))))))))
      (set! (expert-slab-hot-reload-state-prev-top1 st) -1)))
  (void))

;; Proactive context-triggered hot-reload (`((layer . (eid ...)) ...)`).
(def (expert-slab-trigger-context-hot-reload!
       (st : expert-slab-hot-reload-state) prog (pool : pre-wired-pool-state)
       (lays : :vector) (layer-experts-alist : :list)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure)) => :fixnum
  (if (not (expert-slab-hot-reload-state-prefetch-ok? st))
    0
    (let ((nl (vector-length lays)) (n-adv 0))
      (for-each
        (lambda (entry)
          (when (and (pair? entry) (fixnum? (car entry)) (list? (cdr entry)))
            (let ((li (:- (car entry) :fixnum)))
              (when (and (fx>= li 0) (fx< li nl))
                (let* ((lay (vector-ref lays li))
                       (gp  (lay-gu-path-fn lay)) (gb (lay-gu-off-fn lay)) (gs (lay-gu-stride-fn lay))
                       (dp  (lay-dn-path-fn lay)) (db (lay-dn-off-fn lay)) (ds (lay-dn-stride-fn lay)))
                  (for-each
                    (lambda (eid)
                      (when (and (fixnum? eid) (fx< (pre-wired-pool-lookup-slot pool li eid) 0))
                        (gpu-prog-advise-file-range! prog gp (+ gb (* eid gs)) gs)
                        (gpu-prog-advise-file-range! prog dp (+ db (* eid ds)) ds)
                        (set! n-adv (fx+ n-adv 1))
                        (set! (expert-slab-hot-reload-state-advise-calls st)
                          (fx+ (expert-slab-hot-reload-state-advise-calls st) 2))
                        (set! (expert-slab-hot-reload-state-advise-experts st)
                          (fx+ (expert-slab-hot-reload-state-advise-experts st) 1))))
                    (cdr entry)))))))
        layer-experts-alist)
      (when (fx> n-adv 0)
        (set! (expert-slab-hot-reload-state-context-triggers st)
          (fx+ (expert-slab-hot-reload-state-context-triggers st) 1)))
      n-adv)))

(def (expert-slab-hot-reload-stats st) => :list
  (if (not (expert-slab-hot-reload-state? st))
    '()
    (list (cons 'hr-corouter-obs     (expert-slab-hot-reload-state-corouter-obs st))
          (cons 'hr-advise-calls     (expert-slab-hot-reload-state-advise-calls st))
          (cons 'hr-advise-experts   (expert-slab-hot-reload-state-advise-experts st))
          (cons 'hr-advise-hits      (expert-slab-hot-reload-state-advise-hits st))
          (cons 'hr-advise-skips     (expert-slab-hot-reload-state-advise-skips st))
          (cons 'hr-context-triggers (expert-slab-hot-reload-state-context-triggers st))
          (cons 'hr-prefetch-ok?     (expert-slab-hot-reload-state-prefetch-ok? st)))))

;; ============================================================================
;; Single-CB Metal 3 GPU-Resident Indirect Expert-Slab Dispatch Engine
;; ============================================================================
;; Eliminates per-layer CPU<->GPU round-trip stalls on `B = 1` while keeping
;; 100% zero-copy per-expert `bit 62` slices & certified resident-mass gating.
(defstruct expert-slab-ind-table
  ((n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (cap-per-layer : :fixnum)
   (H : :fixnum) (b-x : :fixnum) (save-x-buf : :fixnum) (layer-end-ops : :s32vector)
   (pso-gu-ind-v : :s32vector) (pso-dn-ind-v : :s32vector)
   (e2addr-gu-bufs : :s32vector) (e2addr-dn-bufs : :s32vector) (eff-w-bufs : :s32vector)
   (slot-eids-by-layer : :vector) (miss-flag-buf : :fixnum)
   (miss-u32 : :u32vector) (zero-u32 : :u32vector) (sample-ids-u32 : :u32vector)
   (tape-u8 : :u8vector) (tape-cap : :fixnum)
   (sb-cache : :t) (sb-cache-enc : :t) (sb-cache-rev : :fixnum)
   (fast-1cb-hits : :fixnum) (fast-1cb-fallbacks : :fixnum)
   (superblock-hits : :fixnum) (superblock-misses : :fixnum)
   (consec-clean : :fixnum) (roi-score : :fixnum) (cooldown-left : :fixnum)
   (last-miss-layer : :fixnum) (closed? : :boolean) (coal-st : :t)
   ;; Unified Tier-1 ∪ Elastic Surge ∪ Tier-2 Ring direct GPU addressing (`OEH-4`)
   (t2-ready? : :boolean) (t2-sc : :fixnum)
   (t2-base-gu : :integer) (t2-base-dn : :integer)
   (t2-gs : :integer) (t2-ds : :integer)
   (t2-slot-layer : :s32vector) (t2-slot-eid : :s32vector)
   (t2-binds : :fixnum) (t2-evicts : :fixnum) (t2-tmp2 : :u32vector)
   (surge-cap-extra : :fixnum)
   (q2-surge-cap-extra : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-ind-table)

(def (%ind-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%ind-h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def current-fused-ind-live-h-mbits (make-parameter -1))
(def current-fused-ind-miss-promote-hook (make-parameter #f))

;; Exact disjoint-region DAG descriptors for Coalesced MoE (`COLD || HOT [|| Q2]` overlap).
(def (%ind-record-coal-dag! (dnodes : :vector) (c0 : :fixnum) (mnd : :fixnum)
                            (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                            (h-ma : :fixnum) (h-ym : :fixnum) (h-wb : :fixnum)
                            (h-mf : :fixnum) (h-cm : :fixnum) (h-bv : :fixnum) (h-yp : :fixnum)) => :void
  (vector-set! dnodes c0
    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all)]
                   [(make-dag-access h-wb 'all) (make-dag-access h-bv 'all)
                    (make-dag-access h-cm 'all) (make-dag-access h-mf 'all)] #f))
  (vector-set! dnodes (fx+ c0 1)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'cold)] #f))
  (vector-set! dnodes (fx+ c0 2)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'hot)] #f))
  (if (fx= mnd 8)
    (begin
      (vector-set! dnodes (fx+ c0 3)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                       [(make-dag-access h-ma 'q2)] #f))
      (vector-set! dnodes (fx+ c0 4)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                       [(make-dag-access h-yp 'cold)] #f))
      (vector-set! dnodes (fx+ c0 5)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                       [(make-dag-access h-yp 'hot)] #f))
      (vector-set! dnodes (fx+ c0 6)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'q2)]
                       [(make-dag-access h-yp 'q2)] #f))
      (vector-set! dnodes (fx+ c0 7)
        (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                       [(make-dag-access h-ym 'all)] #f)))
    (begin
      (vector-set! dnodes (fx+ c0 3)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                       [(make-dag-access h-yp 'cold)] #f))
      (vector-set! dnodes (fx+ c0 4)
        (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                       [(make-dag-access h-yp 'hot)] #f))
      (vector-set! dnodes (fx+ c0 5)
        (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                       [(make-dag-access h-ym 'all)] #f))))
  (void))

(def (%ind-ensure-tape! (tbl : expert-slab-ind-table) (need : :fixnum)) => :u8vector
  (if (fx<= need (expert-slab-ind-table-tape-cap tbl))
    (expert-slab-ind-table-tape-u8 tbl)
    (let* ((nc (let lp ((c (fxmax 512 (expert-slab-ind-table-tape-cap tbl))))
                 (if (fx>= c need) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (expert-slab-ind-table-tape-u8 tbl) nt)
      (set! (expert-slab-ind-table-tape-cap tbl) nc)
      nt)))

;; Model-blind discovery of the residual stream buffer `b-x` (from layer 0 `router-op`'s `b0`)
;; and each layer's exact post-merge end-op index (first op >= `merge-lo` writing `b-x`).
(def (%ind-discover-layer-ends prog (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure))
  (let* ((nl   (vector-length lays))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0))
         (r0   (:- (lay-router-fn (vector-ref lays 0)) :fixnum))
         (_    (gpu-prog-read-op prog r0 meta))
         (bx   (:- (u32vector-ref meta 1) :fixnum))
         (ends (make-s32vector nl -1)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let* ((mlo (:- (lay-merge-fn (vector-ref lays l)) :fixnum))
             (lim (if (fx< (fx+ l 1) nl) (:- (lay-router-fn (vector-ref lays (fx+ l 1))) :fixnum) nops)))
        (let scan ((op mlo))
          (if (fx>= op lim)
            (s32vector-set! ends l -1)
            (begin
              (gpu-prog-read-op prog op meta)
              (let* ((k (u32vector-ref meta 0))
                     (w (cond ((or (fx= k +mg-op-merge-norm-scale+) (fx= k +mg-op-residual-add+)) (u32vector-ref meta 3))
                              ((fx= k +mg-op-rmsnorm-add+) (u32vector-ref meta 2))
                              (else -1))))
                (if (fx= w bx)
                  (s32vector-set! ends l (fx+ op 1))
                  (scan (fx+ op 1)))))))))
    (values bx ends)))

(def (%ind-resolve-layer-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let ((gv (make-s32vector nl -1)) (dv (make-s32vector nl -1)) (ok? #t))
    (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
      (let* ((ly (vector-ref lays l))
             (gt (if (procedure? gu-type-fn) (:- (gu-type-fn ly) :fixnum) 2))
             (dt (if (procedure? dn-type-fn) (:- (dn-type-fn ly) :fixnum) 2))
             (gn (case gt ((2) "mg_moe_gu_ind_q4_0") ((12) "mg_moe_gu_ind_q4_k") (else #f)))
             (dn (case dt ((2) "mg_moe_down_ind_q4_0") ((6) "mg_moe_down_ind_q5_0") ((8) "mg_moe_down_ind_q8_0") ((12) "mg_moe_down_ind_q4_k") ((13) "mg_moe_down_ind_q5_k") ((14) "mg_moe_down_ind_q6_k") ((23) "mg_moe_down_ind_iq4xs") (else #f)))
             (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
             (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
        (if (and (fx>= pg 0) (fx>= pd 0)) (begin (s32vector-set! gv l pg) (s32vector-set! dv l pd)) (set! ok? #f))))
    (values ok? gv dv)))

(def (expert-slab-ind-create! prog (nl : :fixnum) (E : :fixnum) (K : :fixnum) (H : :fixnum) (cap : :fixnum)
                              (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure)
                              (lay-gu-type-fn #f) (lay-dn-type-fn #f))
  (let-values (((pso-ok? p-gu-v p-dn-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0) (fx> H 0))
                  (%ind-resolve-layer-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f (make-s32vector 0) (make-s32vector 0)))))
    (if (not pso-ok?)
      #f
      (let-values (((bx ends) (%ind-discover-layer-ends prog lays lay-router-fn lay-merge-fn)))
        (let* ((gbufs (make-s32vector nl -1))
               (dbufs (make-s32vector nl -1))
               (wbufs (make-s32vector nl -1))
               (seids (make-vector nl #f))
               (mflag (gpu-prog-alloc-raw-buf! prog 4 0))
               (savex (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* +single-cb-max-batch+ (fx* H 4))) 0))
               (z64   (make-u8vector (fx* E 8) 0))
               (ok?   (and (fx>= mflag 0) (fx>= savex 0))))
          (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
            (let ((gb (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                  (db (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                  (wb (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 2048 +single-cb-max-batch+) (fx* (fxmax 8 K) 4)) 0)))
              (if (and (fx>= gb 0) (fx>= db 0) (fx>= wb 0))
                (begin (gpu-prog-write-u8! prog gb 0 z64 (fx* E 8)) (gpu-prog-write-u8! prog db 0 z64 (fx* E 8))
                       (s32vector-set! gbufs l gb) (s32vector-set! dbufs l db) (s32vector-set! wbufs l wb)
                       (vector-set! seids l (make-s32vector (fxmax cap E) -1)))
                (begin (when (fx>= gb 0) (gpu-prog-free-buf! prog gb)) (when (fx>= db 0) (gpu-prog-free-buf! prog db))
                       (when (fx>= wb 0) (gpu-prog-free-buf! prog wb)) (set! ok? #f)))))
          (if (not ok?)
            (begin (when (fx>= mflag 0) (gpu-prog-free-buf! prog mflag)) (when (fx>= savex 0) (gpu-prog-free-buf! prog savex))
                   (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                     (when (fx>= (s32vector-ref gbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref gbufs l)))
                     (when (fx>= (s32vector-ref dbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref dbufs l)))
                     (when (fx>= (s32vector-ref wbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref wbufs l))))
                   #f)
            (make-expert-slab-ind-table
              nl E K cap H bx savex ends p-gu-v p-dn-v gbufs dbufs wbufs seids mflag
              (make-u32vector 1 0) (make-u32vector 1 0) (make-u32vector (fxmax 8 K) 0)
              (make-u8vector (fx* 768 +dev-disp-bytes+) 0) 768 (make-hash-table) #f -1
              0 0 0 0 (if (fx>= cap E) 2 0) 8 0 -1 #f (expert-slab-coal-ind-create! prog nl H lays lay-gu-type-fn lay-dn-type-fn)
              #f 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0) 0 0)))))))

(def (expert-slab-ind-preseed-pool! tbl (lays : :vector) (materialize-fn : :procedure)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let* ((t (:- tbl expert-slab-ind-table)) (nl (fxmin (expert-slab-ind-table-n-layers t) (vector-length lays)))
           (E (expert-slab-ind-table-n-experts t)) (K (fxmax 1 (expert-slab-ind-table-top-k t)))
           (cap (expert-slab-ind-table-cap-per-layer t)) (npre (single-cb-preseed-slot-count cap K E)))
      (when (fx> npre 0)
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((lay (vector-ref lays l)))
            (let lp ((e0 0))
              (when (fx< e0 npre)
                (let* ((e1 (fxmin npre (fx+ e0 K)))
                       (chunk (let clp ((j e0) (acc '())) (if (fx>= j e1) (reverse acc) (clp (fx+ j 1) (cons j acc))))))
                  (materialize-fn lay chunk) (lp e1))))))
        (when (fx>= (fx* cap 100) (fx* E 70)) (set! (expert-slab-ind-table-consec-clean t) 2)))))
  (void))

(def (expert-slab-ind-sync-unbind! tbl prog (li : :fixnum) (slot : :fixnum)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let* ((t   (:- tbl expert-slab-ind-table))
           (sev (:- (vector-ref (expert-slab-ind-table-slot-eids-by-layer t) li) :s32vector)))
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (let ((old (s32vector-ref sev slot)))
          (when (fx>= old 0)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) li) old +dev-buf-dummy+)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) li) old +dev-buf-dummy+)
            (s32vector-set! sev slot -1))))))
  (void))

(def (expert-slab-ind-sync-bind! tbl prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum) (gwid : :fixnum) (dwid : :fixnum)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let* ((t   (:- tbl expert-slab-ind-table))
           (sev (:- (vector-ref (expert-slab-ind-table-slot-eids-by-layer t) li) :s32vector)))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) li) eid (bitwise-ior +dev-buf-weight+ gwid))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) li) eid (bitwise-ior +dev-buf-weight+ dwid))
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (s32vector-set! sev slot eid))))
  (void))

;; Direct 64-bit GPU virtual address Tier-1 bind for LUMI `F_NOCACHE` fixed GPU slabs (`0` `mmap` handles).
(def (%ind-write-u64-addr! prog (bid : :fixnum) (eid : :fixnum) (addr : :integer) (tmp2 : :u32vector)) => :void
  (u32vector-set! tmp2 0 (bitwise-and addr #xFFFFFFFF))
  (u32vector-set! tmp2 1 (bitwise-and (arithmetic-shift addr -32) #xFFFFFFFF))
  (gpu-prog-write-u32! prog bid (fx* eid 8) tmp2 2)
  (void))

(def (expert-slab-ind-sync-bind-u64! tbl prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum)
                                     (ga : :integer) (da : :integer)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let* ((t    (:- tbl expert-slab-ind-table))
           (sev  (:- (vector-ref (expert-slab-ind-table-slot-eids-by-layer t) li) :s32vector))
           (tmp2 (expert-slab-ind-table-t2-tmp2 t)))
      (%ind-write-u64-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) li) eid ga tmp2)
      (%ind-write-u64-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) li) eid da tmp2)
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (s32vector-set! sev slot eid))
      (when (expert-slab-ind-table-t2-ready? t)
        (let ((slv  (expert-slab-ind-table-t2-slot-layer t))
              (sev2 (expert-slab-ind-table-t2-slot-eid t))
              (sc   (expert-slab-ind-table-t2-sc t)))
          (do ((s 0 (fx+ s 1))) ((fx>= s sc))
            (when (and (fx= (s32vector-ref slv s) li) (fx= (s32vector-ref sev2 s) eid))
              (s32vector-set! slv s -1)
              (s32vector-set! sev2 s -1)))))))
  (void))

(def (expert-slab-ind-sync-bind-surge-u64! tbl prog (li : :fixnum) (eid : :fixnum)
                                           (ga : :integer) (da : :integer)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let* ((t    (:- tbl expert-slab-ind-table))
           (tmp2 (expert-slab-ind-table-t2-tmp2 t)))
      (when (and (fx>= li 0) (fx< li (expert-slab-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-ind-table-n-experts t)))
        (%ind-write-u64-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) li) eid ga tmp2)
        (%ind-write-u64-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) li) eid da tmp2)
        (when (expert-slab-ind-table-t2-ready? t)
          (let ((slv  (expert-slab-ind-table-t2-slot-layer t))
                (sev2 (expert-slab-ind-table-t2-slot-eid t))
                (sc   (expert-slab-ind-table-t2-sc t)))
            (do ((s 0 (fx+ s 1))) ((fx>= s sc))
              (when (and (fx= (s32vector-ref slv s) li) (fx= (s32vector-ref sev2 s) eid))
                (s32vector-set! slv s -1)
                (s32vector-set! sev2 s -1))))))))
  (void))

(def (expert-slab-ind-sync-unbind-eid! tbl prog (li : :fixnum) (eid : :fixnum)) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let ((t (:- tbl expert-slab-ind-table)))
      (when (and (fx>= li 0) (fx< li (expert-slab-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-ind-table-n-experts t)))
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) li) eid +dev-buf-dummy+)
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) li) eid +dev-buf-dummy+))))
  (void))

(def (expert-slab-ind-set-surge-cap-extra! tbl (extra : :fixnum)) => :void
  (when (expert-slab-ind-table? tbl)
    (set! (expert-slab-ind-table-surge-cap-extra (:- tbl expert-slab-ind-table)) (fxmax 0 extra)))
  (void))

(def (expert-slab-ind-set-q2-surge-cap-extra! tbl (extra : :fixnum)) => :void
  (when (expert-slab-ind-table? tbl)
    (set! (expert-slab-ind-table-q2-surge-cap-extra (:- tbl expert-slab-ind-table)) (fxmax 0 extra)))
  (void))

(def (expert-slab-ind-attach-t2-ring!
       tbl prog (sc : :fixnum) (sgu-buf : :fixnum) (sdn-buf : :fixnum)
       (gs : :integer) (ds : :integer)) => :boolean
  (if (or (not (expert-slab-ind-table? tbl))
          (expert-slab-ind-table-closed? (:- tbl expert-slab-ind-table))
          (fx<= sc 0) (fx< sgu-buf 0) (fx< sdn-buf 0) (<= gs 0) (<= ds 0))
    #f
    (let* ((t    (:- tbl expert-slab-ind-table))
           (tmp2 (expert-slab-ind-table-t2-tmp2 t))
           (gb0  (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) 0))
           (db0  (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) 0))
           (rcg  (gpu-prog-write-handle-gpu-addr! prog gb0 0 (%ind-h-dev sgu-buf)))
           (rcd  (gpu-prog-write-handle-gpu-addr! prog db0 0 (%ind-h-dev sdn-buf))))
      (if (and (fixnum? rcg) (fx= rcg 0) (fixnum? rcd) (fx= rcd 0))
        (let* ((bg (begin (gpu-prog-read-u32! prog gb0 0 tmp2 2)
                          (+ (u32vector-ref tmp2 0) (* (u32vector-ref tmp2 1) 4294967296))))
               (bd (begin (gpu-prog-read-u32! prog db0 0 tmp2 2)
                          (+ (u32vector-ref tmp2 0) (* (u32vector-ref tmp2 1) 4294967296)))))
          (gpu-prog-write-handle-gpu-addr! prog gb0 0 +dev-buf-dummy+)
          (gpu-prog-write-handle-gpu-addr! prog db0 0 +dev-buf-dummy+)
          (if (and (> bg 0) (> bd 0))
            (begin
              (set! (expert-slab-ind-table-t2-ready? t) #t)
              (set! (expert-slab-ind-table-t2-sc t) sc)
              (set! (expert-slab-ind-table-t2-base-gu t) bg)
              (set! (expert-slab-ind-table-t2-base-dn t) bd)
              (set! (expert-slab-ind-table-t2-gs t) gs)
              (set! (expert-slab-ind-table-t2-ds t) ds)
              (set! (expert-slab-ind-table-t2-slot-layer t) (make-s32vector sc -1))
              (set! (expert-slab-ind-table-t2-slot-eid t) (make-s32vector sc -1))
              #t)
            #f))
        #f))))

(def (expert-slab-ind-t2-unbind-slot!
       tbl prog pool (s : :fixnum) (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (and (expert-slab-ind-table? tbl) (pre-wired-pool-state? pool))
    (let ((t (:- tbl expert-slab-ind-table)))
      (when (and (not (expert-slab-ind-table-closed? t))
                 (expert-slab-ind-table-t2-ready? t)
                 (fx>= s 0) (fx< s (expert-slab-ind-table-t2-sc t)))
        (let* ((slv (expert-slab-ind-table-t2-slot-layer t))
               (sev (expert-slab-ind-table-t2-slot-eid t))
               (oli (s32vector-ref slv s))
               (oe  (s32vector-ref sev s)))
          (when (and (fx>= oli 0) (fx>= oe 0))
            (s32vector-set! slv s -1)
            (s32vector-set! sev s -1)
            (when (and (fx< (pre-wired-pool-lookup-slot pool oli oe) 0)
                       (or (not (procedure? surge-lookup-fn))
                           (fx< (:- (surge-lookup-fn oli oe) :fixnum) 0)))
              (unless (and (procedure? q2-restore-fn) (q2-restore-fn oli oe))
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) oli) oe +dev-buf-dummy+)
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) oli) oe +dev-buf-dummy+))
              (set! (expert-slab-ind-table-t2-evicts t)
                (fx+ (expert-slab-ind-table-t2-evicts t) 1))))))))
  (void))

(def (expert-slab-ind-t2-bind-slot!
       tbl prog pool (s : :fixnum) (li : :fixnum) (eid : :fixnum)
       (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (and (expert-slab-ind-table? tbl) (pre-wired-pool-state? pool))
    (let ((t (:- tbl expert-slab-ind-table)))
      (when (and (not (expert-slab-ind-table-closed? t))
                 (expert-slab-ind-table-t2-ready? t)
                 (fx>= s 0) (fx< s (expert-slab-ind-table-t2-sc t))
                 (fx>= li 0) (fx< li (expert-slab-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-ind-table-n-experts t))
                 (fx< (pre-wired-pool-lookup-slot pool li eid) 0)
                 (or (not (procedure? surge-lookup-fn))
                     (fx< (:- (surge-lookup-fn li eid) :fixnum) 0)))
        (let ((oli (s32vector-ref (expert-slab-ind-table-t2-slot-layer t) s))
              (oe  (s32vector-ref (expert-slab-ind-table-t2-slot-eid t) s)))
          (when (and (fx>= oli 0) (fx>= oe 0) (not (and (fx= oli li) (fx= oe eid))))
            (expert-slab-ind-t2-unbind-slot! tbl prog pool s surge-lookup-fn q2-restore-fn)))
        (let ((tmp2 (expert-slab-ind-table-t2-tmp2 t)))
          (%ind-write-u64-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-gu-bufs t) li) eid
            (+ (expert-slab-ind-table-t2-base-gu t) (* s (expert-slab-ind-table-t2-gs t))) tmp2)
          (%ind-write-u64-addr! prog (s32vector-ref (expert-slab-ind-table-e2addr-dn-bufs t) li) eid
            (+ (expert-slab-ind-table-t2-base-dn t) (* s (expert-slab-ind-table-t2-ds t))) tmp2)
          (s32vector-set! (expert-slab-ind-table-t2-slot-layer t) s li)
          (s32vector-set! (expert-slab-ind-table-t2-slot-eid t) s eid)
          (set! (expert-slab-ind-table-t2-binds t)
            (fx+ (expert-slab-ind-table-t2-binds t) 1))))))
  (void))

;; Lookup authoritative `compiled-tape-template` for `tu8` in `enc`'s tape cache (ONCE on SB miss).
(def (%ind-find-seg-tpl (enc : graph-tape-encoder) tu8)
  (let ((found #f))
    (hash-for-each
      (lambda (_k v)
        (when (and (not found) (compiled-tape-template? v)
                   (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) tu8))
          (set! found v)))
      (graph-tape-encoder-tape-cache enc))
    found))

;; Assemble contiguous super-block `[s .. e]` with per-layer `save-x[li]` checkpoints,
;; Shannon Wave-Union `u-cap` (`SWU-1`), and concurrent DAG barrier elision (`SWU-2`),
;; returning `(values tape cur p0-offs p1-offs all-tpl-found? conc?)`.
(def (%ind-assemble-sb!
       (tbl : expert-slab-ind-table) (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (save-x? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (u-cap : :fixnum := 0) (surge-1cb? : :boolean := #f))
  (let* ((cnt   (fx+ (fx- e s) 1)) (p-gu-v (expert-slab-ind-table-pso-gu-ind-v tbl))
         (p-dn-v (expert-slab-ind-table-pso-dn-ind-v tbl)) (gbufs (expert-slab-ind-table-e2addr-gu-bufs tbl))
         (dbufs (expert-slab-ind-table-e2addr-dn-bufs tbl)) (wbufs (expert-slab-ind-table-eff-w-bufs tbl))
         (ends  (expert-slab-ind-table-layer-end-ops tbl)) (h-mf (%ind-h-dev (expert-slab-ind-table-miss-flag-buf tbl)))
         (h-bx  (%ind-h-dev (expert-slab-ind-table-b-x tbl))) (h-sx (%ind-h-dev (expert-slab-ind-table-save-x-buf tbl)))
         (xb    (fx* B (fx* (expert-slab-ind-table-H tbl) 4)))
         (coal  (expert-slab-ind-table-coal-st tbl)) (coal? (expert-slab-coal-ind-admissible? coal B (expert-slab-ind-table-H tbl) (expert-slab-ind-table-top-k tbl)))
         (q2-ext (if (fx>= fl-spec-q16 65536) 0 (expert-slab-ind-table-q2-surge-cap-extra tbl)))
         (emit-q2? (fx> q2-ext 0))
         ;; Exact dispatch count per MoE layer (`8` with active `Q2_0_OPT` bucket, `6` legacy Dual-Bucket, `2` Direct Indirect).
         (mnd   (if coal? (expert-slab-coal-ind-layer-dispatch-count (:- coal expert-slab-coal-ind-state) emit-q2?) 2))
         (q4-eff (fxmin (expert-slab-ind-table-n-experts tbl)
                        (fx+ (expert-slab-ind-table-cap-per-layer tbl)
                             (expert-slab-ind-table-surge-cap-extra tbl))))
         (eff-c (fxmin (expert-slab-ind-table-n-experts tbl) (fx+ q4-eff q2-ext)))
         (psx?  (and (fx<= B +single-cb-max-batch+) (fx< q4-eff (expert-slab-ind-table-n-experts tbl))))
         (segs  '()) (tot-nd (if save-x? 2 1)))
    (let lp ((k 0) (cur-op blk-lo))
      (if (fx>= k cnt)
        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op blk-hi B pos0 blk-lm? akb)))
          (set! segs (cons (vector 'seg tu8 nd) segs)) (set! tot-nd (fx+ tot-nd nd)))
        (let* ((lay (vector-ref lvec (fx+ s k))) (li (:- (lay-idx-fn lay) :fixnum))
               (gu-op (:- (lay-gu-op-fn lay) :fixnum)) (mlo (:- (lay-merge-lo-fn lay) :fixnum))
               (eop (if (and psx? (fx> k 0)) (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec (fx+ s (fx- k 1)))) :fixnum)) -1)))
          (if (and (fx> eop cur-op) (fx< eop gu-op))
            (let-values (((u1 n1 _s1) (graph-tape-compile-or-patch-range! enc cur-op eop B pos0 #f akb)))
              (let-values (((u2 n2 _s2) (graph-tape-compile-or-patch-range! enc eop gu-op B pos0 #f akb)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg u2 n2) (cons (vector 'svx li) (cons (vector 'seg u1 n1) segs)))))
                (set! tot-nd (fx+ tot-nd (fx+ n1 (fx+ n2 (fx+ mnd 1)))))))
            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
              (set! segs (cons (vector 'moe lay) (cons (vector 'seg tu8 nd) segs)))
              (set! tot-nd (fx+ tot-nd (fx+ nd mnd)))))
          (lp (fx+ k 1) mlo))))
    (let ((tape (%ind-ensure-tape! tbl (fx+ tot-nd 34)))
          (dnodes (make-vector (fx+ tot-nd 34) #f))
          (cur 0) (p0-acc '()) (p1-acc '()) (ok-tpl? (fx<= B 16)))
      (when save-x?
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-blit-copy+ 0 xb 0 0 0 0 0
          (list (list 0 h-bx 0) (list 1 h-sx (if psx? (fx* (:- (lay-idx-fn (vector-ref lvec s)) :fixnum) xb) 0))) '())
        (vector-set! dnodes 0 (make-dag-node '() '() #t))
        (set! cur 1))
      (pack-gpu-dispatch-256b! tape cur +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
      (vector-set! dnodes cur (make-dag-node '() '() #t))
      (set! cur (fx+ cur 1))
      (for-each
        (lambda (it)
          (case (vector-ref it 0)
            ((seg) (let ((su (vector-ref it 1)) (nd (vector-ref it 2)))
                     (when (fx> nd 0)
                       (let ((boff (fx* cur +dev-disp-bytes+))
                             (snv  (graph-tape-dag-lookup su)))
                         (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) tape boff)
                         (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                           (vector-set! dnodes (fx+ cur j)
                             (if (and (vector? snv) (fx< j (vector-length snv)))
                               (vector-ref snv j)
                               (dag-extract-conservative-node su j))))
                         (when ok-tpl?
                           (let ((tpl (%ind-find-seg-tpl enc su)))
                             (if tpl
                               (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                     (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                                 (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                                   (set! p0-acc (cons (fx+ boff (u32vector-ref v0 j)) p0-acc)))
                                 (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                                   (set! p1-acc (cons (fx+ boff (u32vector-ref v1 j)) p1-acc))))
                               (set! ok-tpl? #f))))
                         (set! cur (fx+ cur nd))))))
            ((svx) (pack-gpu-dispatch-256b! tape cur +dev-disp-blit-copy+ 0 xb 0 0 0 0 0
                     (list (list 0 h-bx 0) (list 1 h-sx (fx* (vector-ref it 1) xb))) '())
                   (vector-set! dnodes cur (make-dag-node '() '() #t))
                   (set! cur (fx+ cur 1)))
            ((moe) (let* ((lay (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum)) (H (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                          (E (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum)) (act (:- (lay-act-fn lay) :fixnum))
                          (kmin (if (fx>= fl-spec-q16 65536) K (ect-moe-shannon-k-min K fl-spec-q16)))
                          (h-hm  (%ind-h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                          (h-ids (%ind-h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                          (h-tw  (%ind-h-dev (:- (lay-b-w-fn lay) :fixnum)))
                          (h-ma  (%ind-h-dev (:- (lay-b-act-fn lay) :fixnum)))
                          (h-ym  (%ind-h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                          (h-wb  (%ind-h-dev (s32vector-ref wbufs li)))
                          (c0    cur))
                     (if coal?
                       (let ((cs (:- coal expert-slab-coal-ind-state)))
                         (set! cur (expert-slab-coal-ind-pack-layer!
                                     cs tape cur li B H ff-e E K act kmin fl-root-q16 fl-spec-q16
                                     (s32vector-ref gbufs li) (s32vector-ref dbufs li) (s32vector-ref wbufs li) h-mf
                                     (:- (lay-b-hm-fn lay) :fixnum) (:- (lay-b-ids-fn lay) :fixnum)
                                     (:- (lay-b-w-fn lay) :fixnum) (:- (lay-b-act-fn lay) :fixnum)
                                     (:- (lay-b-ym-fn lay) :fixnum) u-cap emit-q2?))
                         (%ind-record-coal-dag! dnodes c0 mnd h-ids h-tw h-hm h-ma h-ym h-wb h-mf
                           (%ind-h-dev (expert-slab-coal-ind-state-coal-meta-buf cs))
                           (%ind-h-dev (expert-slab-coal-ind-state-bk-valid-buf cs))
                           (%ind-h-dev (expert-slab-coal-ind-state-ym-tmp-buf cs))))
                       (begin
                         (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%ind-ceil-div ff-e 4) (fx* B K) 1 64 1 1
                           (list (list 0 (%ind-h-dev (s32vector-ref gbufs li))) (list 1 h-ids) (list 2 h-tw) (list 3 h-hm) (list 4 h-ma) (list 5 h-wb) (list 6 h-mf))
                           (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 fl-root-q16) (list 12 fl-spec-q16) (list 13 (fxior (fxarithmetic-shift-left li 16) (fxior (fxarithmetic-shift-left (fxand kmin 255) 8) (fxand act 255))))))
                         (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%ind-ceil-div H 4) B 1 256 1 1
                           (list (list 0 (%ind-h-dev (s32vector-ref dbufs li))) (list 1 h-ids) (list 2 h-ma) (list 3 h-wb) (list 4 h-ym) (list 5 h-mf))
                           (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                         (vector-set! dnodes c0
                           (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all)]
                                          [(make-dag-access h-ma 'all) (make-dag-access h-wb 'all) (make-dag-access h-mf 'all)] #f))
                         (vector-set! dnodes (fx+ c0 1)
                           (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-ma 'all) (make-dag-access h-wb 'all)]
                                          [(make-dag-access h-ym 'all) (make-dag-access h-mf 'all)] #f))
                         (set! cur (fx+ cur 2))))))))
        (reverse segs))
      (let ((p0v (list->u32vector (reverse p0-acc)))
            (p1v (list->u32vector (reverse p1-acc))))
        (if (swu-surge-concurrent-dag-admissible?
              (wavefront-inram-concurrent-dag-enabled?) ok-tpl? B
              eff-c (expert-slab-ind-table-n-experts tbl) surge-1cb?)
          (let ((nv (make-vector cur #f))
                (par (lambda (fn items)
                       (let* ((v   (list->vector items))
                              (ln  (vector-length v))
                              (out (make-vector ln #f)))
                         (default-ws-pool-for-each-range! 4 ln
                           (lambda (_wid _scratch lo hi)
                             (do ((i lo (fx+ i 1))) ((fx>= i hi))
                               (vector-set! out i (fn (vector-ref v i))))))
                         (vector->list out)))))
            (do ((k 0 (fx+ k 1))) ((fx>= k cur))
              (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
            (let-values (((du8 dnd dp0 dp1 _nb _ns)
                          (dag-compile-segmented-concurrent-tape! tape nv p0v p1v par)))
              (values du8 dnd dp0 dp1 ok-tpl? #t)))
          (values tape cur p0v p1v ok-tpl? #f))))))

;; Execute contiguous super-block `[s .. e]` using zero-allocation cached templates + O(1) `pos0` patch.
(def (expert-slab-ind-run-superblock!
       (tbl : expert-slab-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (save-x? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (tail-tape-pair #f) (u-cap : :fixnum := 0) (surge-1cb? : :boolean := #f)) => :fixnum
  (let* ((mf-id  (expert-slab-ind-table-miss-flag-buf tbl))
         (ext-nd (if (pair? tail-tape-pair) (cdr tail-tape-pair) 0))
         (comp?  (let ((cf (graph-tape-encoder-oopp-compacted-fn enc))) (and cf (cf))))
         (use-c? (and (fx<= B 16) (not comp?) (fx<= ext-nd 32)))
         (rev    (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                      (object-state-revision (graph-tape-encoder-tape-state enc)))))
    (when (and use-c? (or (not (eq? enc (expert-slab-ind-table-sb-cache-enc tbl)))
                          (not (fx= rev (expert-slab-ind-table-sb-cache-rev tbl)))))
      (hash-clear! (expert-slab-ind-table-sb-cache tbl))
      (set! (expert-slab-ind-table-sb-cache-enc tbl) enc) (set! (expert-slab-ind-table-sb-cache-rev tbl) rev))
    (let-values (((tape base-nd conc?)
                  (if (not use-c?)
                    (let-values (((u n _p0 _p1 _ok c?)
                                  (%ind-assemble-sb! tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 save-x?
                                    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                    lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                                    u-cap surge-1cb?)))
                      (values u n c?))
                    (let* ((rw    (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
                           (rb-fn (graph-tape-encoder-runtime-bufs-fn enc))
                           (rb    (and rb-fn (rb-fn)))
                           (tokb  (if (and (vector? rb) (fx> (vector-length rb) 0)) (vector-ref rb 0) -1))
                           (planb (if (and (vector? rb) (fx> (vector-length rb) 1)) (vector-ref rb 1) -1))
                           (mtmp  (if (and (vector? rb) (fx> (vector-length rb) 3)) (vector-ref rb 3) -1))
                           (ooppb (if (and (vector? rb) (fx> (vector-length rb) 8)) (vector-ref rb 8) -1))
                           (key   (list B s e blk-lo blk-hi blk-lm? akb fl-root-q16 fl-spec-q16 save-x? u-cap surge-1cb?
                                        (fx> (expert-slab-ind-table-q2-surge-cap-extra tbl) 0)
                                        (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                                        (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                                        (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)
                                        tokb planb mtmp ooppb))
                           (ht    (expert-slab-ind-table-sb-cache tbl)) (ent (hash-get ht key)))
                      (if ent
                        (let ((u (vector-ref ent 0)))
                          (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
                          (values u (vector-ref ent 1) (vector-ref ent 4)))
                        (let-values (((tA nA p0v p1v ok-tpl? c?)
                                      (%ind-assemble-sb! tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 save-x?
                                        lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                        lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                                        u-cap surge-1cb?)))
                          (if ok-tpl?
                            (let ((uA (make-u8vector (fx* (fx+ nA 34) +dev-disp-bytes+) 0)))
                              (subu8vector-move! tA 0 (fx* nA +dev-disp-bytes+) uA 0)
                              (hash-put! ht key (vector uA nA p0v p1v c?)) (values uA nA c?))
                            (values tA nA c?))))))))
      (let ((tb-bar (if (and (fx> ext-nd 0) conc? (dag-tape-concurrent? (car tail-tape-pair) ext-nd)) 1 0)))
        (when (fx> ext-nd 0)
          (when (not use-c?) (set! tape (%ind-ensure-tape! tbl (fx+ base-nd (fx+ tb-bar ext-nd)))))
          (when (fx> tb-bar 0) (pack-gpu-barrier-256b! tape base-nd))
          (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) tape (fx* (fx+ base-nd tb-bar) +dev-disp-bytes+)))
        (gpu-prog-write-u32! prog mf-id 0 (expert-slab-ind-table-zero-u32 tbl) 1)
        (let ((tk (gpu-prog-submit-tape! prog tape (fx+ base-nd (fx+ tb-bar ext-nd)) 0)))
          (if (fx< tk 0) -1
            (let ((wrc (gpu-prog-wait-ticket! prog tk)))
              (if (not (fx= wrc 0)) -1
                (let ((mv (expert-slab-ind-table-miss-u32 tbl)))
                  (gpu-prog-read-u32! prog mf-id 0 mv 1) (u32vector-ref mv 0))))))))))

;; Unified Online ROI-Gated Single-CB Indirect MoE Dispatcher for `B = 1..16`:
;; ALL `B = 1..16` (decode `B=1`, speculative verify `B=2..16`, short prompt prefill)
;; run through per-layer `save-x[miss-li]` checkpointed Mode-A / ROI-adaptive Mode-B
;; with ZERO prefix re-execution on miss and Root-Exact spine sanctity!
(def (expert-slab-ind-try-submit!
       (tbl : expert-slab-ind-table) prog (enc : graph-tape-encoder) (pool : pre-wired-pool-state)
       hrst (all-lays : :vector) (lvec : :vector) (B : :fixnum)
       (op-start : :fixnum) (op-end : :fixnum) (pos0 : :fixnum) (lm? : :boolean) (akb : :fixnum)
       (cert-alpha-q16 : :fixnum) (res-floor-q16 : :fixnum) (run-exact-subrange! : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure))
  (let* ((raw-cap (expert-slab-ind-table-cap-per-layer tbl))
         (ck  (cond ((fx>= res-floor-q16 65536) 'zero-ulp-exact) ((fx>= res-floor-q16 52429) 'argmax-invariant) (else 'bounded-kl)))
         (ck-rk   (case ck ((zero-ulp-exact) 2) ((argmax-invariant) 1) (else 0)))
         (q4-ext  (expert-slab-ind-table-surge-cap-extra tbl))
         ;; Strict `EQD-2a` Zero-ULP isolation: `Q2_0_OPT` slots count `0` under `ZeroUlpExact`!
         (q2-ext  (if (fx>= ck-rk 2) 0 (expert-slab-ind-table-q2-surge-cap-extra tbl)))
         (sg-ext  (fx+ q4-ext q2-ext))
         (E   (expert-slab-ind-table-n-experts tbl))
         (cap (fxmin E (fx+ raw-cap sg-ext)))
         (K   (expert-slab-ind-table-top-k tbl))
         (cd  (expert-slab-ind-table-cooldown-left tbl))
         (fl-eff (bounded-kl-b1-effective-floor-q16 ck res-floor-q16))
         (bkl-p (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct))))
         (raw-ex-p (:- (.@ ChatWaveConvergenceSpec. exact-min-cap-pct) :fixnum))
         ;; When Ontology-Intent Elastic Surge is mounted with Tier-2 direct GPU ring (`ESD-2`),
         ;; admit checkpointed Mode-B/Mode-A Single-CB across `B = 1..16` under the K-scaled
         ;; Shannon working-set invariant (`surge >= K ∧ eff >= 2*K`) with per-layer `save-x` resume.
         (surge-1cb? (esd-fused-surge-single-cb-admissible?
                       (expert-slab-ind-table-closed? tbl)
                       (and (gpu-prog-has-recurrent? prog) #t)
                       (expert-slab-ind-table-t2-ready? tbl)
                       B +single-cb-max-batch+ cd sg-ext cap E K))
         (ex-p  raw-ex-p))
    (cond
      ((and (fx>= cap E) (fx>= B 17)
            (expert-slab-prefill-amx-ind-try-submit!
              (expert-slab-ind-table-coal-st tbl) (expert-slab-ind-table-e2addr-gu-bufs tbl) (expert-slab-ind-table-e2addr-dn-bufs tbl) prog enc lvec B op-start op-end pos0 lm? akb
              lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))
       => (lambda (tk) tk))
      ((fx> cd 0) (set! (expert-slab-ind-table-cooldown-left tbl) (fx- cd 1)) #f)
      ((not (or surge-1cb?
                (and (single-cb-batch-admissible? (expert-slab-ind-table-closed? tbl) (and (gpu-prog-has-recurrent? prog) #t) B cap E cd)
                     (live-single-cb-b1-cert-admissible? B cap E fl-eff bkl-p ex-p))))
       #f)
      (else
       (let* ((m        (vector-length lvec))
              (ends     (expert-slab-ind-table-layer-end-ops tbl))
              (fl-root  (if (and surge-1cb? (fx< cap E) (or (fx>= B 2) (fx= ck-rk 1)))
                          (eqd-surge-coalesced-root-floor-q16 #t ck-rk res-floor-q16 (fxmax 2 B) cap E)
                          (single-cb-row-floor-q16 B 0 fl-eff res-floor-q16)))
              (fl-spec  (swu-coalesced-spec-floor-q16 ck-rk res-floor-q16 B surge-1cb?))
              (live-h   (:- (current-fused-ind-live-h-mbits) :fixnum))
              (ad-pct   (wavefront-inram-mi-preserving-union-cap-pct
                          B ck-rk (fx>= live-h 0) (fxmax 0 live-h)
                          (wavefront-inram-effective-union-cap-pct)))
              ;; `EQD-5`: Dual-Tier Surge Speculative Wave-Union Fidelity Cap (`20..28` on `Q4+Q2`!)
              (u-cap    (eqd-dual-tier-spec-union-cap surge-1cb? fl-spec B K cap q2-ext E ad-pct))
              (bx       (expert-slab-ind-table-b-x tbl))
              (savex    (expert-slab-ind-table-save-x-buf tbl))
              (xbytes   (fx* B (fx* (expert-slab-ind-table-H tbl) 4)))
              (split    (fxmin 4 (fx- m 1)))
              (split-op (and (fx= B 1) (fx>= m 8) (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec (fx- split 1))) :fixnum))))
              (can-split? (and (fixnum? split-op) (fx> split-op op-start) (fx< split-op op-end)))
              (full?    (or (fx>= cap E)
                            (and surge-1cb?
                                 (or (fx= B 1)
                                     (and (fx<= B 8)
                                          (expert-slab-coal-ind-admissible?
                                            (expert-slab-ind-table-coal-st tbl) B
                                            (expert-slab-ind-table-H tbl) K)))
                                 (fx>= (expert-slab-ind-table-consec-clean tbl) 1))
                            (wavefront-mode-a-batch-admissible?
                              #f B cap E fl-eff can-split?
                              (expert-slab-ind-table-consec-clean tbl)
                              (:- (.@ WavefrontGroupedGemmPolicy. mode-a-promote-consec-bkl) :fixnum)
                              bkl-p ex-p
                              (:- (.@ WavefrontGroupedGemmPolicy. mode-a-batched-max-b) :fixnum))))
              (tb       (and (swu-surge-lmhead-tail-fuse-admissible?
                               B cap E surge-1cb? full?
                               (expert-slab-ind-table-consec-clean tbl))
                             (current-fused-lmhead-tail-tape)))
              (tpair    (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1)))))
         ;; Unified `B = 1..16` Checkpointed Mode-A (`full?`) + ROI-Adaptive Mode-B (`3 -> 6 -> 10`L).
         ;; Zero prefix re-execution on miss via per-layer `save-x[miss-li]` direct resume!
         (let* ((sb-ovr (current-single-cb-superblock-layers))
                (blk-sz (if (fixnum? sb-ovr) (fxmax 2 (:- sb-ovr :fixnum)) (ect-moe-mode-b-adaptive-span cap E (expert-slab-ind-table-roi-score tbl) m)))
                (raw-mm (ics-bkl-mode-b-max-layer-misses m cap E fl-eff (wave-gov-single-cb-max-layer-misses m cap E)))
                ;; Per-layer `save-x[miss-li]` direct resume avoids prefix re-exec; fail-fast at `3` misses
                ;; when under partial Ontology-Intent Surge (`ZeroUlpExact`) so unrelated prompts never thrash!
                (max-mm (if (and surge-1cb? (fx>= fl-eff 65536) (fx< (fx* cap 100) (fx* E ex-p)))
                          3
                          (fxmax raw-mm (fxquotient m 3))))
                (mk-chunks
                  (lambda (s0 e0 lo0 hi0 lm0?)
                    (let blp ((s s0) (lo lo0) (acc '()))
                      (if (fx> s e0) (reverse acc)
                        (let* ((e (fxmin e0 (fx- (fx+ s blk-sz) 1))) (last? (fx= e e0))
                               (hi (if last? hi0 (let ((eop (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec e)) :fixnum)))) (if (and (fixnum? eop) (fx> eop lo) (fx< eop hi0)) eop hi0)))))
                          (blp (if (fx= hi hi0) (fx+ e0 1) (fx+ e 1)) hi (cons (vector s (if (fx= hi hi0) e0 e) lo hi (and (fx= hi hi0) lm0?)) acc)))))))
                (halves (if full? (list (vector 0 (fx- m 1) op-start op-end lm?)) (mk-chunks 0 (fx- m 1) op-start op-end lm?))))
           (let hlp ((hs halves) (hits-n 0) (misses-n 0) (bailed? #f))
             (if (null? hs)
               (begin
                 (unless bailed?
                   (let-values (((nroi ncd) (ect-moe-mode-b-token-roi-step (expert-slab-ind-table-roi-score tbl) m hits-n misses-n 0)))
                     (set! (expert-slab-ind-table-roi-score tbl) nroi)
                     (when (fx> ncd 0) (set! (expert-slab-ind-table-cooldown-left tbl) ncd))))
                 (when full?
                   (if (fx= misses-n 0)
                     (let ((hits (fx+ (expert-slab-ind-table-fast-1cb-hits tbl) 1)))
                       (set! (expert-slab-ind-table-fast-1cb-hits tbl) hits)
                       (when (and (fx= B 1)
                                  (expert-slab-hot-reload-state? hrst)
                                  (fx= (fxmodulo hits (fxmax 1 (:- (.@ (expert-slab-hot-reload-state-policy (:- hrst expert-slab-hot-reload-state)) corouter-sample-stride) :fixnum))) 0))
                         (let ((sids (expert-slab-ind-table-sample-ids-u32 tbl)))
                           (let lp ((idx 0) (ptop -1))
                             (when (fx< idx m)
                               (let* ((lay (vector-ref lvec idx)) (li (:- (lay-idx-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum)))
                                 (gpu-prog-read-u32! prog (:- (lay-b-ids-fn lay) :fixnum) 0 sids K)
                                 (let ((eids (let elp ((k 0) (a '())) (if (fx>= k K) (reverse a) (elp (fx+ k 1) (cons (u32vector-ref sids k) a))))))
                                   (when (and (fx> li 0) (fx>= ptop 0) (pair? eids)) (pre-wired-pool-corouter-observe! pool (fx- li 1) ptop eids))
                                   (lp (fx+ idx 1) (if (pair? eids) (car eids) -1)))))))))
                     (set! (expert-slab-ind-table-fast-1cb-fallbacks tbl) (fx+ (expert-slab-ind-table-fast-1cb-fallbacks tbl) 1))))
                 ;; Keep checkpointed Mode-A sticky on single-layer misses (`misses-n <= 1`, 2 CBs vs 30 CBs!)
                 ;; and only reset `consec-clean` when `misses-n >= 2` or full-tail bailout occurs.
                 (set! (expert-slab-ind-table-consec-clean tbl)
                       (if (or bailed? (fx>= misses-n 2))
                         0
                         (fx+ (expert-slab-ind-table-consec-clean tbl) 1)))
                 (gpu-prog-submit-tape! prog (expert-slab-ind-table-tape-u8 tbl) 0 0))
               (let* ((h   (car hs)) (htpair (and (null? (cdr hs)) tpair))
                      (s   (vector-ref h 0)) (e (vector-ref h 1))
                      (lo  (vector-ref h 2)) (hi (vector-ref h 3)) (hlm? (vector-ref h 4))
                      (mf  (expert-slab-ind-run-superblock!
                             tbl prog enc lvec s e B lo hi pos0 hlm? akb fl-root fl-spec (and (fx< cap E) (fx> lo op-start))
                             lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                             lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                             htpair u-cap surge-1cb?)))
                 (let-values (((_nroi ncd restore-x?) (single-cb-mode-b-block-outcome mf (expert-slab-ind-table-roi-score tbl))))
                   (if (not restore-x?)
                     (begin
                       (when htpair (vector-set! tb 2 #t))
                       (set! (expert-slab-ind-table-superblock-hits tbl) (fx+ (expert-slab-ind-table-superblock-hits tbl) 1))
                       (hlp (cdr hs) (fx+ hits-n 1) misses-n bailed?))
                     ;; Per-layer `save-x[miss-li]` direct resume (ZERO prefix re-execution!).
                     (let* ((nm      (fx+ misses-n 1))
                            (miss-li (if (fx> mf 0) (fx- mf 1) -1))
                            (mk      (let flp ((k s))
                                       (cond ((fx> k e) -1)
                                             ((fx= (:- (lay-idx-fn (vector-ref lvec k)) :fixnum) miss-li) k)
                                             (else (flp (fx+ k 1)))))))
                       (when (fx< mf 0) (set! (expert-slab-ind-table-cooldown-left tbl) (fxmax 1 ncd)))
                       (set! (expert-slab-ind-table-superblock-misses tbl) (fx+ (expert-slab-ind-table-superblock-misses tbl) 1))
                       (when (fx>= miss-li 0) (set! (expert-slab-ind-table-last-miss-layer tbl) miss-li))
                       (if (and (fx>= mk s) (fx<= mk e))
                         (let* ((m-lo   (if (fx> mk s) (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec (fx- mk 1))) :fixnum)) lo))
                                (m-hi   (if (fx= mk e) hi (s32vector-ref ends miss-li)))
                                (valid? (and (or (fx= mk s) (and (fx> m-lo lo) (fx< m-lo hi)))
                                             (or (fx= mk e) (and (fx> m-hi m-lo) (fx< m-hi hi))))))
                           (when (and valid? (fx> m-lo op-start))
                             (gpu-prog-copy-buf! prog savex (fx* miss-li xbytes) prog bx 0 xbytes))
                           (cond
                             ((not valid?)
                              (when (fx> lo op-start)
                                (gpu-prog-copy-buf! prog savex (fx* (:- (lay-idx-fn (vector-ref lvec s)) :fixnum) xbytes) prog bx 0 xbytes))
                              (let ((etk (run-exact-subrange! lo op-end (if lm? 1 0))))
                                (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) #f (hlp '() hits-n nm #t))))
                             ((fx>= nm max-mm)
                              (let-values (((nroi2 ncd2) (ect-moe-mode-b-token-roi-step (expert-slab-ind-table-roi-score tbl) m hits-n nm (fx- m mk))))
                                (set! (expert-slab-ind-table-roi-score tbl) nroi2) (when (fx> ncd2 0) (set! (expert-slab-ind-table-cooldown-left tbl) ncd2)))
                              (let ((etk (run-exact-subrange! m-lo op-end (if lm? 1 0))))
                                (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) #f (hlp '() hits-n nm #t))))
                             (else
                              (let ((etk (run-exact-subrange! m-lo m-hi (if (and (fx= m-hi hi) hlm?) 1 0))))
                                (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) #f
                                  (begin
                                    (let ((bhk (current-fused-ind-miss-promote-hook)))
                                      (when (and surge-1cb? (procedure? bhk) (fx>= miss-li 0))
                                        (bhk miss-li B)))
                                    (if (and (fx< mk e) (fx< m-hi hi))
                                      (hlp (append (mk-chunks (fx+ mk 1) e m-hi hi hlm?) (cdr hs)) hits-n nm bailed?)
                                      (hlp (cdr hs) hits-n nm bailed?))))))))
                         (begin
                           (when (fx> lo op-start)
                             (gpu-prog-copy-buf! prog savex (fx* (:- (lay-idx-fn (vector-ref lvec s)) :fixnum) xbytes) prog bx 0 xbytes))
                           (let ((etk (run-exact-subrange! lo op-end (if lm? 1 0))))
                             (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) #f (hlp '() hits-n nm #t)))))))))))))))))

(def (expert-slab-b1-safe-floor-q16 cert-kind (floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum)
                                    (sg-ext : :fixnum := 0) (K : :fixnum := 0)) => :fixnum
  (let* ((fl (bounded-kl-b1-effective-floor-q16 cert-kind floor-q16))
         (mp (fxmin (:- (.@ (current-epistemic-collapse-think-oopp-spec) think-bkl-min-cap-pct) :fixnum)
                    (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct)))))
         (sg-ok? (and (fx> sg-ext 0) (fx> K 0) (fx>= sg-ext K) (fx>= cap (fx* K 2)))))
    (if (and (not sg-ok?) (fx> E 0) (fx< fl 52429) (fx< (fx* (fxmax 0 cap) 100) (fx* E mp))) 52429 fl)))

(def (expert-slab-ind-try-submit-b1! tbl prog enc pool hrst all-lays lvec op-start op-end pos0 lm? akb . rest)
  (apply expert-slab-ind-try-submit! tbl prog enc pool hrst all-lays lvec 1 op-start op-end pos0 lm? akb rest))

(def (expert-slab-ind-close! tbl prog) => :void
  (when (and (expert-slab-ind-table? tbl) (not (expert-slab-ind-table-closed? tbl)))
    (let ((t (:- tbl expert-slab-ind-table)))
      (set! (expert-slab-ind-table-closed? t) #t)
      (when prog
        (let ((nl    (expert-slab-ind-table-n-layers t))
              (gbufs (expert-slab-ind-table-e2addr-gu-bufs t))
              (dbufs (expert-slab-ind-table-e2addr-dn-bufs t))
              (wbufs (expert-slab-ind-table-eff-w-bufs t)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (when (fx>= (s32vector-ref gbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref gbufs l)) (s32vector-set! gbufs l -1))
            (when (fx>= (s32vector-ref dbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref dbufs l)) (s32vector-set! dbufs l -1))
            (when (fx>= (s32vector-ref wbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref wbufs l)) (s32vector-set! wbufs l -1)))
          (when (fx>= (expert-slab-ind-table-save-x-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-ind-table-save-x-buf t))
            (set! (expert-slab-ind-table-save-x-buf t) -1))
          (expert-slab-coal-ind-close! (expert-slab-ind-table-coal-st t) prog)
          (when (fx>= (expert-slab-ind-table-miss-flag-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-ind-table-miss-flag-buf t))
            (set! (expert-slab-ind-table-miss-flag-buf t) -1))))))
  (void))

(def (expert-slab-ind-stats tbl) => :list
  (if (not (expert-slab-ind-table? tbl))
    '()
    (let ((t (:- tbl expert-slab-ind-table)))
      (list (cons 'ind-fast-1cb-hits      (expert-slab-ind-table-fast-1cb-hits t))
            (cons 'ind-fast-1cb-fallbacks (expert-slab-ind-table-fast-1cb-fallbacks t))
            (cons 'ind-superblock-hits    (expert-slab-ind-table-superblock-hits t))
            (cons 'ind-superblock-misses  (expert-slab-ind-table-superblock-misses t))
            (cons 'ind-last-miss-layer    (expert-slab-ind-table-last-miss-layer t))))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative C4-Ordered Composable Rewriter Stack (`runtime/wavefront/composable-rewriter-stack.ss`).
;;;
;;; Matches `dev/proofs/lean/persistent-cps-mimo/FourDimComposedServingSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder` + Theorems 5..11 + `[RED-NEG 36..38]`).
;;;
;;; Guarantees canonical evaluation order regardless of enable/disable order
;;; across ALL three `graph-tape-encoder` hook planes (`Theorem BC-5` in
;;; `BatchedCertifiedSuper32AndStackSafety.lean` + `FourDimComposedServingSafety.lean`):
;;;   - `op-rewriter` top-down:
;;;       1. `certified-super32`    (Law 7 continuous `InformationCertificate.`, `B = 1..16`, `is_tree in {0,1,2}`)
;;;       2. `mimo-sparse-topm`     (Fused Dim 1 × Dim 3 Sparse-MIMO + `strict_fs` Exact MIMO Split-K Fallback)
;;;       3. `super-topm`           (Single-CB Top-M fallback if attached without `mimo-sparse-topm`)
;;;       4. `mimo-flash`           (Dim 3 exact GQA×Batch KV-shared Split-K flash decoding, `B = 1..16`)
;;;       5. `super32`              (Dim 1A legacy exact annihilation at `B = 1`)
;;;       6. `persistent-megakernel`(Dim 2 `Q4_0_GPU` 256t / raw `Q4_0` 128t PVM at `B = 1`)
;;;       7. `q4gpu-arena`          (Base `Q4_0_GPU` Pareto arena for residual `B = 1..64`)
;;;       8. `caller-external`      (Any pre-existing caller rewriter installed before C4 stack)
;;;   - `pre-submit-hook`: `certified-super32-auto` -> `mimo-sparse-topm` -> `super-topm-auto` -> `mimo-flash-bank` -> `external-pre-sub`
;;;   - `post-op-hook`:    `holographic-router-tap` (op 8, `B >= 1` RO) -> `holographic-moe-corouter` (op 8, `B = 3..16` root-exact) -> `logit-entropy-sensor` (op 20, `B = 1..64` RO) -> `external-post-op`
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutex, ZERO new CLI flags or env vars.

(import :std/sync/atomic :std/sync/concurrent (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/algorithms/cold-boot-and-mmap-prefill-policy
                 turn-allow-sync-arena-pack?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-dense-arena-admissible?
                 wave-gov-q4gpu-arena-min-batch
                 wave-gov-holographic-moe-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 lightweight-accel-floor-ram-mb
                 dense-pvm-live-profile)
        (only-in :tao3k/kontinuum/std/algorithms/weight-wiring-and-attention-cert-policy
                 certified-attention-upgrade-admissible?
                 entropy-sensor-attach-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy
                 holographic-moe-attach-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-swap-used-mib
                 host-memory-telemetry-kernel-pressure-level)
        (only-in "device-program.ss" gpu-prog-has-recurrent? gpu-program-has-moe?)
        (only-in "pre-wired-expert-slab-driver.ss"
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?)
        (only-in "super-topm-topology.ss" super-topm-discover-global-layers)
        "graph-dispatch-encoder.ss"
        "superstage-fusion-rewriter.ss"
        "gpu-weight-arena.ss"
        "q4k-gpu-weight-arena.ss"
        "super32-graph-rewriter.ss"
        "mimo-flash-rewriter.ss"
        "super-topm-rewriter.ss"
        "mimo-sparse-topm-driver.ss"
        "certified-super32-driver.ss"
        "holographic-router-tap.ss"
        "holographic-moe-corouter.ss"
        "logit-entropy-sensor.ss"
        "persistent-megakernel-rewriter.ss")

(export
  (struct-out c4-rewriter-stack)
  create-c4-rewriter-stack
  c4-rewriter-stack-sync!
  c4-register-post-tap-hook!
  c4-register-pre-submit-hook!
  c4-rewriter-stack-set-superstage!
  c4-rewriter-stack-attach-superstage!
  c4-rewriter-stack-attach-live-four-dim!
  c4-q4gpu-session-admissible?
  rewriter-stack-upgrade-deferred-arena!
  c4-rewriter-stack-free-owned!
  c4-rewriter-stack-set-q4gpu!
  c4-rewriter-stack-set-q4kgpu!
  c4-rewriter-stack-set-pvm!
  c4-rewriter-stack-set-super32!
  c4-rewriter-stack-set-mimo-flash!
  c4-rewriter-stack-set-super-topm!
  c4-rewriter-stack-set-mimo-sparse-topm!
  c4-rewriter-stack-set-certified-super32!
  c4-rewriter-stack-set-holographic-tap!
  c4-rewriter-stack-set-holographic-moe-corouter!
  c4-rewriter-stack-set-logit-entropy-sensor!
  c4-rewriter-stack-q4gpu-arena
  c4-rewriter-stack-active-mimo-flash
  c4-rewriter-stack-active-mimo-sparse-topm
  c4-rewriter-stack-active-certified-super32
  c4-rewriter-stack-active-holographic-tap
  c4-rewriter-stack-active-holographic-moe-corouter
  c4-rewriter-stack-active-logit-entropy-sensor
  c4-rewriter-stack-requires-full-kv?
  c4-rewriter-stack-on-turn-reset!
  c4-rewriter-stack-sync-hologram-after-prefill!
  c4-rewriter-stack-active-layers
  c4-rewriter-stack-with-pvm-suspended
  C4RewriterStack. composable-rewriter-stack-fault-count reset-composable-rewriter-stack-fault-count!)

(def *composable-rewriter-stack-fault-count* (make-atomic-fxbox 0))
(def (composable-rewriter-stack-fault-count) => :fixnum (atomic-fxbox-ref *composable-rewriter-stack-fault-count* (memory-order acquire)))
(def (reset-composable-rewriter-stack-fault-count!) => :void (atomic-fxbox-set! *composable-rewriter-stack-fault-count* 0 (memory-order release)) (void))
(def (%composable-rewriter-stack-record-fault! _e) (atomic-fxbox-fetch-add! *composable-rewriter-stack-fault-count* 1 (memory-order relaxed)) (void))

;; SB-18: Per-`tenc` auxiliary post-op tap registry (`dflash-mtap` / `dflash-taps`)
;; preserved cleanly across every `c4-rewriter-stack-sync!` with strict idempotency:
;; re-registering a tap replaces the prior tap wrapper over the saved base hook instead
;; of infinitely nesting duplicate `(c4-post-tap ...)` wrappers.
(def +c4-post-tap-hooks+ (make-concurrent-table 8 eq? eq?-hash))
(def +c4-post-tap-base-hooks+ (make-concurrent-table 8 eq? eq?-hash))

(def (%c4-chain-post-tap-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (let* ((cur  (graph-tape-encoder-post-op-hook tenc))
         (ctag (and cur (car cur)))
         (base (if (and (pair? ctag) (eq? (car ctag) 'c4-post-tap))
                 (concurrent-table-ref +c4-post-tap-base-hooks+ tenc #f)
                 (begin
                   (if cur
                     (concurrent-table-set! +c4-post-tap-base-hooks+ tenc cur)
                     (concurrent-table-delete! +c4-post-tap-base-hooks+ tenc))
                   cur)))
         (pfn  (and base (cdr base)))
         (ptag (and base (car base))))
    (graph-tape-set-post-op-hook! tenc (list 'c4-post-tap tag ptag)
      (lambda (op-i op B emit-tg! mark-nd!)
        (when pfn (pfn op-i op B emit-tg! mark-nd!))
        (leaf-fn op-i op B emit-tg! mark-nd!))))
  (void))

(def (c4-register-post-tap-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (concurrent-table-set! +c4-post-tap-hooks+ tenc (cons tag leaf-fn))
  (%c4-chain-post-tap-hook! tenc tag leaf-fn)
  (void))

;; SB-18b: Per-`tenc` auxiliary pre-submit hook registry (`dflash-tap-rows`) preserved
;; across every `c4-rewriter-stack-sync!` with strict idempotency so attaching later C4
;; layers (e.g. `logit-entropy-sensor` after `dflash-engine-install-tap-hook!`) NEVER
;; wipes `e.last-tap-rows` tracking on warm-cache prefill waves.
(def +c4-pre-submit-hooks+ (make-concurrent-table 8 eq? eq?-hash))
(def +c4-pre-submit-base-hooks+ (make-concurrent-table 8 eq? eq?-hash))

(def (%c4-chain-pre-submit-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (let* ((cur  (graph-tape-encoder-pre-submit-hook tenc))
         (ctag (and cur (car cur)))
         (base (if (and (pair? ctag) (eq? (car ctag) 'c4-pre-submit))
                 (concurrent-table-ref +c4-pre-submit-base-hooks+ tenc #f)
                 (begin
                   (if cur
                     (concurrent-table-set! +c4-pre-submit-base-hooks+ tenc cur)
                     (concurrent-table-delete! +c4-pre-submit-base-hooks+ tenc))
                   cur)))
         (pfn  (and base (cdr base)))
         (ptag (and base (car base))))
    (graph-tape-set-pre-submit-hook! tenc (list 'c4-pre-submit tag ptag)
      (lambda (enc op-start op-end B pos0 lm? akb)
        (leaf-fn enc op-start op-end B pos0 lm? akb)
        (when pfn (pfn enc op-start op-end B pos0 lm? akb)))))
  (void))

(def (c4-register-pre-submit-hook! (tenc : graph-tape-encoder) tag (leaf-fn : :procedure)) => :void
  (concurrent-table-set! +c4-pre-submit-hooks+ tenc (cons tag leaf-fn))
  (%c4-chain-pre-submit-hook! tenc tag leaf-fn)
  (void))

(defstruct c4-rewriter-stack
  (external-prev        ;; saved external `op-rewriter` `(tag . fn)` or `#f`
   external-pre-sub     ;; saved external `pre-submit-hook` `(tag . fn)` or `#f`
   external-post-op     ;; saved external `post-op-hook` `(tag . fn)` or `#f`
   superstage-bank      ;; `#f` or `superstage-fusion-bank` (0-ULP GDN+L2 & RMSNorm+Merge)
   q4gpu-entry          ;; `#f` or `(vector arena mode min-b max-b)`
   q4kgpu-entry         ;; `#f` or `(vector arena min-b max-b)`
   pvm-bank             ;; `#f` or `persistent-megakernel-bank`
   super32-bank         ;; `#f` or `super32-layer-bank`
   mimo-flash-bank      ;; `#f` or `mimo-flash-bank` (Dim 3 exact KV-shared Split-K)
   super-topm-bank      ;; `#f` or `super-topm-bank`
   mimo-sparse-topm     ;; `#f` or `mimo-sparse-topm-bank` (Fused Dim 1 × Dim 3)
   certified-super32    ;; `#f` or `certified-super32-bank` (Law 7 SSOT)
   holographic-tap      ;; `#f` or `holographic-router-tap` (Law 8 SSOT)
   holographic-moe-cr   ;; `#f` or `holographic-moe-corouter` (Law 7 x Law 8 SSOT)
   logit-entropy-sens   ;; `#f` or `logit-entropy-sensor` (Law 1 in-silicon sensor)
   (installed? : :boolean))
  final: #t
  id: tao3k/kontinuum#c4-rewriter-stack)

(def (create-c4-rewriter-stack) => c4-rewriter-stack
  (make-c4-rewriter-stack #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f))

;; Restore raw `op-rewriter`, `pre-submit-hook`, and `post-op-hook` onto `tenc`.
(def (%restore-raw-rewriter! (tenc : graph-tape-encoder) prev prev-ps prev-po) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (concurrent-table-delete! +c4-pre-submit-base-hooks+ tenc)
  (if prev-ps
    (graph-tape-set-pre-submit-hook! tenc (car prev-ps) (cdr prev-ps))
    (graph-tape-clear-pre-submit-hook! tenc))
  (concurrent-table-delete! +c4-post-tap-base-hooks+ tenc)
  (if prev-po
    (graph-tape-set-post-op-hook! tenc (car prev-po) (cdr prev-po))
    (graph-tape-clear-post-op-hook! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

;; Deterministically rebuild ALL three `tenc` hook planes in strict canonical C4 order:
;; bottom-up install: `external` -> `q4gpu-arena` -> `persistent-megakernel` ->
;;   `super32` -> `super-topm` -> `certified-super32` (+ `holographic-router-tap` post-op)
;; => top-down dispatch order: `certified-super32` -> `super-topm` -> `super32` ->
;;   `persistent-megakernel` -> `q4gpu-arena` -> `external`.
(def (c4-rewriter-stack-sync! (stack : c4-rewriter-stack)
                              (tenc : graph-tape-encoder)) => :void
  (using (st stack :- c4-rewriter-stack)
    (let ((any-active?
            (and (or st.superstage-bank st.q4gpu-entry st.q4kgpu-entry st.pvm-bank st.super32-bank st.mimo-flash-bank
                     st.super-topm-bank st.mimo-sparse-topm st.certified-super32
                     st.holographic-tap st.holographic-moe-cr st.logit-entropy-sens)
                 #t)))
      ;; Never disturb caller-owned hooks on `tenc` if this stack has
      ;; never been activated and still has zero active layers.
      (when (or any-active? st.installed?)
        ;; Capture any pre-existing external caller hooks on initial activation
        ;; (excluding registered `c4-post-tap` hooks so SB-18 never double-invokes them).
        (when (and any-active? (not st.installed?))
          (set! st.external-prev (graph-tape-encoder-op-rewriter tenc))
          (let ((ps (graph-tape-encoder-pre-submit-hook tenc)))
            (set! st.external-pre-sub
              (if (and (pair? ps) (pair? (car ps)) (eq? (caar ps) 'c4-pre-submit)) #f ps)))
          (let ((po (graph-tape-encoder-post-op-hook tenc)))
            (set! st.external-post-op
              (if (and (pair? po) (pair? (car po)) (eq? (caar po) 'c4-post-tap)) #f po)))
          (set! st.installed? #t))
        ;; Always reset all three planes to external baseline first, then layer bottom-up
        (%restore-raw-rewriter! tenc st.external-prev st.external-pre-sub st.external-post-op)
        (if (not any-active?)
          (begin
            (set! st.external-prev #f)
            (set! st.external-pre-sub #f)
            (set! st.external-post-op #f)
            (set! st.installed? #f))
          (begin
            (when (superstage-fusion-bank? st.superstage-bank)
              (superstage-fusion-bank-install-rewriter!
                tenc (:- st.superstage-bank superstage-fusion-bank)))
            (when (vector? st.q4gpu-entry)
              (let ((q4 (:- st.q4gpu-entry :vector)))
                (q4gpu-arena-install-rewriter!
                  (:- (vector-ref q4 0) q4gpu-weight-arena)
                  tenc
                  (vector-ref q4 1)
                  (vector-ref q4 2)
                  (vector-ref q4 3))))
            (when (vector? st.q4kgpu-entry)
              (let ((q4k (:- st.q4kgpu-entry :vector)))
                (q4kgpu-arena-install-rewriter!
                  (:- (vector-ref q4k 0) q4kgpu-weight-arena)
                  tenc
                  (vector-ref q4k 1)
                  (vector-ref q4k 2))))
            (when (persistent-megakernel-bank? st.pvm-bank)
              (persistent-megakernel-bank-install-rewriter!
                tenc (:- st.pvm-bank persistent-megakernel-bank)))
            (when (super32-layer-bank? st.super32-bank)
              (super32-layer-bank-install-rewriter!
                tenc (:- st.super32-bank super32-layer-bank)))
            (when (mimo-flash-bank? st.mimo-flash-bank)
              (mimo-flash-bank-install-rewriter!
                tenc (:- st.mimo-flash-bank mimo-flash-bank)))
            (when (super-topm-bank? st.super-topm-bank)
              (super-topm-bank-install-rewriter!
                tenc (:- st.super-topm-bank super-topm-bank)))
            (when (mimo-sparse-topm-bank? st.mimo-sparse-topm)
              (mimo-sparse-topm-bank-install-rewriter!
                tenc (:- st.mimo-sparse-topm mimo-sparse-topm-bank)))
            (when (certified-super32-bank? st.certified-super32)
              (certified-super32-bank-install-rewriter!
                tenc (:- st.certified-super32 certified-super32-bank)))
            (when (logit-entropy-sensor? st.logit-entropy-sens)
              (logit-entropy-sensor-install!
                tenc (:- st.logit-entropy-sens logit-entropy-sensor)))
            (when (holographic-moe-corouter? st.holographic-moe-cr)
              (holographic-moe-corouter-install!
                tenc (:- st.holographic-moe-cr holographic-moe-corouter)))
            (when (holographic-router-tap? st.holographic-tap)
              (holographic-router-tap-install!
                tenc (:- st.holographic-tap holographic-router-tap)))))
        (let ((ps (concurrent-table-ref +c4-pre-submit-hooks+ tenc #f)))
          (when (pair? ps)
            (%c4-chain-pre-submit-hook! tenc (car ps) (cdr ps))))
        (let ((pt (concurrent-table-ref +c4-post-tap-hooks+ tenc #f)))
          (when (pair? pt)
            (%c4-chain-post-tap-hook! tenc (car pt) (cdr pt)))))))
  (void))

(def (c4-rewriter-stack-set-superstage! (stack : c4-rewriter-stack)
                                        (tenc : graph-tape-encoder)
                                        bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.superstage-bank (if (superstage-fusion-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-attach-superstage! (stack : c4-rewriter-stack)
                                           (tenc : graph-tape-encoder))
  (let ((bank (superstage-fusion-bank-discover! tenc)))
    (if (or (fx> (superstage-fusion-bank-plan-gdn-conv-l2 bank) 0)
            (fx> (superstage-fusion-bank-plan-rmsnorm-merge bank) 0)
            (fx> (superstage-fusion-bank-plan-router-dual bank) 0)
            (fx> (superstage-fusion-bank-plan-router-tri bank) 0))
      (begin
        (c4-rewriter-stack-set-superstage! stack tenc bank)
        bank)
      #f)))

;; Session-boot `Q4GpuWeightArena.` admission (`SC-6`):
;; Admits non-hook dense models as before AND In-RAM Strided MoE shared-dense `Q4_0`
;; backbones strictly when live UMA headroom, pressure == 0, swap, and pack cap hold.
(def (c4-q4gpu-session-admissible? prog (tenc : graph-tape-encoder) enable-q4gpu?) => :boolean
  (cond
    ((not prog) #f)
    ((not (graph-tape-has-range-submit-hook? tenc))
     (if (eq? enable-q4gpu? 'auto) (q4gpu-arena-admissible-dense? prog) (not (not enable-q4gpu?))))
    ((eq? enable-q4gpu? #f) #f)
    (else
     (let* ((pdrv   (pre-wired-expert-slab-driver-for-prog prog))
            (inram? (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv))))
       (if (not inram?)
         #f
         (let* ((est-b  (q4gpu-arena-estimate-bytes prog))
                (est-mb (quotient (+ est-b 1048575) 1048576))
                (tel    (host-os-detailed-memory-telemetry))
                (avail  (host-memory-telemetry-effective-avail-mib tel))
                (swu    (host-memory-telemetry-swap-used-mib tel))
                (prs    (host-memory-telemetry-kernel-pressure-level tel))
                (da-flr (:- (.@ WaveExecutionGovernorSpec. dense-arena-headroom-floor-mib) :fixnum))
                (da-swp (:- (.@ WaveExecutionGovernorSpec. dense-arena-max-idle-swap-mib) :fixnum)))
           (q4gpu-arena-moe-inram-headroom-admissible?
             #t #t #f #t 0 avail est-mb da-flr swu prs da-swp +q4gpu-moe-inram-max-pack-mib+)))))))

;; SSOT `0-ULP` Live 4D Serving Stack Attachment (`FourDimLiveServingAndTokenBudgetSafety.lean`,
;; Theorems `FDLS-1..FDLS-3` & `[RED-NEG-FDLS-1]`):
;;   - Dim 2 `SuperstageFusionRewriter.` (`0 B` GPU alloc): always attached when patterns exist.
;;   - Dim 3 `MimoFlashAttentionBank.` (`< 4 MiB` GPU alloc): always attached on global-GQA models.
;;   - Dim 2 `Q4GpuWeightArena.` (`pareto-f32`) + `PersistentMegakernelVM`: attached iff non-MoE,
;;     `Q4_0` dense admissible, AND `avail-ram-mb >= est-pack-mb + floor-ram-mb`.
(def (c4-rewriter-stack-attach-live-four-dim! (stack : c4-rewriter-stack)
                                              prog
                                              (tenc : graph-tape-encoder)
                                              (avail-ram-mb : :fixnum)
                                              (floor-ram-mb : :fixnum := 8192)
                                              allow-sync-arena-pack?: (allow-pack? : :boolean := #t)
                                              swap-used-mb: (swap-used-mb : :fixnum := 0)
                                              pressure-level: (pressure-level : :fixnum := 0)) => :list
  (when prog (gpu-prog-has-recurrent? prog))
  (let* ((ssf      (c4-rewriter-stack-attach-superstage! stack tenc))
         (g-layers (if prog (super-topm-discover-global-layers prog) '()))
         (mimo     (and prog (pair? g-layers)
                        (with-catch
                          (lambda (e)
                            (display "[c4-stack] mimo-flash attach skipped: " (host-console-error-port))
                            (display-exception e (host-console-error-port))
                            #f)
                          (lambda ()
                            (let ((mb (mimo-flash-bank-discover! prog)))
                              (c4-rewriter-stack-set-mimo-flash! stack tenc mb)
                              mb)))))
         (has-rec? (and prog (gpu-prog-has-recurrent? prog)))
         (has-moe? (and prog (gpu-program-has-moe? prog)))
         (inram?   (and has-moe?
                        (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
                          (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv)))))
         (q4-min-b (wave-gov-q4gpu-arena-min-batch has-rec? has-moe?))
         (est-b    (if (and prog (or (not has-moe?) inram?)) (q4gpu-arena-estimate-bytes prog) 0))
         (est-mb   (quotient (+ est-b 1048575) 1048576))
         (da-flr   (:- (.@ WaveExecutionGovernorSpec. dense-arena-headroom-floor-mib) :fixnum))
         (da-swp   (:- (.@ WaveExecutionGovernorSpec. dense-arena-max-idle-swap-mib) :fixnum))
         (admit-q4 (and (<= est-b +q4gpu-auto-max-dense-bytes+)
                        (turn-allow-sync-arena-pack? allow-pack? 0 avail-ram-mb est-mb floor-ram-mb)
                        (if has-moe?
                          (q4gpu-arena-moe-inram-headroom-admissible?
                            #t inram? #f allow-pack? 0 avail-ram-mb est-mb
                            (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp
                            +q4gpu-moe-inram-max-pack-mib+)
                          (wave-gov-dense-arena-admissible?
                            #f #f allow-pack? 0 avail-ram-mb est-mb
                            (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp))))
         (q4ar     (and admit-q4
                        (with-catch
                          (lambda (e)
                            (display "[c4-stack] q4gpu-arena attach skipped: " (host-console-error-port))
                            (display-exception e (host-console-error-port))
                            #f)
                          (lambda ()
                            (let ((a (q4gpu-arena-create prog)))
                              (when (q4gpu-weight-arena? a)
                                (c4-rewriter-stack-set-q4gpu!
                                  stack tenc a mode: 'pareto-f32 min-b: q4-min-b max-b: 64))
                              a)))))
         (est-kb   (if (and prog (not (q4gpu-weight-arena? q4ar)) (or (not has-moe?) inram?))
                     (q4kgpu-arena-estimate-bytes prog)
                     0))
         (est-kmb  (quotient (+ est-kb 1048575) 1048576))
         (admit-q4k (and (fx> est-kmb 0)
                         (<= est-kb +q4gpu-auto-max-dense-bytes+)
                         (turn-allow-sync-arena-pack? allow-pack? 0 avail-ram-mb est-kmb floor-ram-mb)
                         (if has-moe?
                           (and (fx>= (host-memory-telemetry-total-ram-mib (host-os-detailed-memory-telemetry)) 49152)
                                (fx>= avail-ram-mb (fx+ est-kmb 16384))
                                (q4gpu-arena-moe-inram-headroom-admissible?
                                  #t inram? #f allow-pack? 0 avail-ram-mb est-kmb
                                  (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp
                                  +q4gpu-moe-inram-max-pack-mib+))
                           (wave-gov-dense-arena-admissible?
                             #f #f allow-pack? 0 avail-ram-mb est-kmb
                             (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp))))
         (q4kar    (and admit-q4k
                        (with-catch
                          (lambda (e)
                            (display "[c4-stack] q4kgpu-arena attach skipped: " (host-console-error-port))
                            (display-exception e (host-console-error-port))
                            #f)
                          (lambda ()
                            (let ((a (q4kgpu-arena-create prog)))
                              (when (q4kgpu-weight-arena? a)
                                (c4-rewriter-stack-set-q4kgpu!
                                  stack tenc a min-b: 3 max-b: 64))
                              a)))))
         (les      (and prog
                        (entropy-sensor-attach-admissible?
                          #t (and (logit-entropy-sensor? (c4-rewriter-stack-logit-entropy-sens stack)) #t) 528)
                        (with-catch
                          (lambda (e)
                            (display "[c4-stack] logit-entropy-sensor attach skipped: " (host-console-error-port))
                            (display-exception e (host-console-error-port))
                            #f)
                          (lambda ()
                            (let ((s (logit-entropy-sensor-discover! prog)))
                              (if (and (logit-entropy-sensor? s)
                                       (logit-entropy-sensor-supported? s)
                                       (entropy-sensor-attach-admissible?
                                         #t #f (logit-entropy-sensor-observer-bytes s)))
                                (begin (c4-rewriter-stack-set-logit-entropy-sensor! stack tenc s) s)
                                (begin (when (logit-entropy-sensor? s) (logit-entropy-sensor-free! s)) #f)))))))
         (pvm      (and (q4gpu-weight-arena? q4ar)
                        (with-catch
                          (lambda (e)
                            (display "[c4-stack] persistent-megakernel attach skipped: " (host-console-error-port))
                            (display-exception e (host-console-error-port))
                            #f)
                          (lambda ()
                            (let* ((prof (dense-pvm-live-profile #t has-moe?))
                                   (b    (and (not (eq? prof 'disabled))
                                              (persistent-megakernel-bank-create!
                                                prog profile: prof q4gpu-arena: q4ar))))
                              (when (persistent-megakernel-bank? b)
                                (c4-rewriter-stack-set-pvm! stack tenc b))
                              b))))))
    `((superstage-fusion     . ,(and (superstage-fusion-bank? ssf) #t))
      (mimo-flash            . ,(and (mimo-flash-bank? mimo) #t))
      (logit-entropy-sensor  . ,(and (logit-entropy-sensor? les) #t))
      (q4gpu-arena           . ,(and (q4gpu-weight-arena? q4ar) #t))
      (q4kgpu-arena          . ,(and (q4kgpu-weight-arena? q4kar) #t))
      (persistent-megakernel . ,(and (persistent-megakernel-bank? pvm) #t))
      (est-pack-mb           . ,(if (fx> est-mb 0) est-mb est-kmb))
      (active-layers         . ,(c4-rewriter-stack-active-layers stack)))))

;; Quiescent deferred upgrade: attaches packed `Q4_0_GPU` arena + Persistent Megakernel VM
;; on dense models AND strict `0-ULP` Certified Super32 attention (`ZeroUlpExactCert.`) on
;; BOTH dense and MoE global-GQA models once `active-turns == 0` and RAM headroom holds.
(def (rewriter-stack-upgrade-deferred-arena!
       (stack : c4-rewriter-stack)
       prog
       (tenc : graph-tape-encoder)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (floor-ram-mb : :fixnum := 8192)
       allow-sync-pack?: (allow-pack? : :boolean := #t)
       swap-used-mb: (swap-used-mb : :fixnum := 0)
       pressure-level: (pressure-level : :fixnum := 0)
       skip-certified-super32?: (skip-cs32? : :boolean := #f)) => :boolean
  (when prog (gpu-prog-has-recurrent? prog))
  (using (st stack :- c4-rewriter-stack)
    (let* ((has-rec? (and prog (gpu-prog-has-recurrent? prog)))
           (has-moe? (and prog (gpu-program-has-moe? prog)))
           (inram?   (and has-moe?
                          (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
                            (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv)))))
           (q4-min-b (wave-gov-q4gpu-arena-min-batch has-rec? has-moe?))
           (has-q4?  (and (vector? st.q4gpu-entry) #t))
           (est-b    (if (and prog (or (not has-moe?) inram?) (not has-q4?))
                       (q4gpu-arena-estimate-bytes prog)
                       0))
           (est-mb   (quotient (+ est-b 1048575) 1048576))
           (da-flr   (:- (.@ WaveExecutionGovernorSpec. dense-arena-headroom-floor-mib) :fixnum))
           (da-swp   (:- (.@ WaveExecutionGovernorSpec. dense-arena-max-idle-swap-mib) :fixnum))
           (admit-q4 (and (<= est-b +q4gpu-auto-max-dense-bytes+)
                          (if has-moe?
                            (q4gpu-arena-moe-inram-headroom-admissible?
                              #t inram? has-q4? allow-pack? active-turns avail-ram-mb est-mb
                              (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp
                              +q4gpu-moe-inram-max-pack-mib+)
                            (wave-gov-dense-arena-admissible?
                              #f has-q4? allow-pack? active-turns avail-ram-mb est-mb
                              (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp))))
           (q4-ok?   (if (not admit-q4)
                       #f
                       (let* ((q4ar (with-catch
                                      (lambda (e)
                                        (display "[c4-stack] deferred q4gpu-arena upgrade skipped: " (host-console-error-port))
                                        (display-exception e (host-console-error-port))
                                        #f)
                                      (lambda ()
                                        (let ((a (q4gpu-arena-create prog)))
                                          (when (q4gpu-weight-arena? a)
                                            (c4-rewriter-stack-set-q4gpu!
                                              stack tenc a mode: 'pareto-f32 min-b: q4-min-b max-b: 64))
                                          a))))
                              (_pvm (and (q4gpu-weight-arena? q4ar)
                                         (with-catch
                                           (lambda (e)
                                             (display "[c4-stack] deferred persistent-megakernel upgrade skipped: " (host-console-error-port))
                                             (display-exception e (host-console-error-port))
                                             #f)
                                           (lambda ()
                                             (let* ((prof (dense-pvm-live-profile #t has-moe?))
                                                    (b    (and (not (eq? prof 'disabled))
                                                               (persistent-megakernel-bank-create!
                                                                 prog profile: prof q4gpu-arena: q4ar))))
                                               (when (persistent-megakernel-bank? b)
                                                 (c4-rewriter-stack-set-pvm! stack tenc b))
                                               b))))))
                         (and (q4gpu-weight-arena? q4ar) #t))))
           (has-q4k? (and (vector? st.q4kgpu-entry) #t))
           (est-kb   (if (and prog (not has-q4?) (not q4-ok?) (not has-q4k?) (or (not has-moe?) inram?))
                       (q4kgpu-arena-estimate-bytes prog)
                       0))
           (est-kmb  (quotient (+ est-kb 1048575) 1048576))
           (admit-q4k (and (fx> est-kmb 0)
                           (<= est-kb +q4gpu-auto-max-dense-bytes+)
                           (if has-moe?
                             (and (fx>= (host-memory-telemetry-total-ram-mib (host-os-detailed-memory-telemetry)) 49152)
                                  (fx>= avail-ram-mb (fx+ est-kmb 16384))
                                  (q4gpu-arena-moe-inram-headroom-admissible?
                                    #t inram? has-q4k? allow-pack? active-turns avail-ram-mb est-kmb
                                    (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp
                                    +q4gpu-moe-inram-max-pack-mib+))
                             (wave-gov-dense-arena-admissible?
                               #f has-q4k? allow-pack? active-turns avail-ram-mb est-kmb
                               (fxmin floor-ram-mb da-flr) swap-used-mb pressure-level da-swp))))
           (q4k-ok?  (if (not admit-q4k)
                       #f
                       (let ((a (with-catch
                                  (lambda (e)
                                    (display "[c4-stack] deferred q4kgpu-arena upgrade skipped: " (host-console-error-port))
                                    (display-exception e (host-console-error-port))
                                    #f)
                                  (lambda ()
                                    (let ((ar (q4kgpu-arena-create prog)))
                                      (when (q4kgpu-weight-arena? ar)
                                        (c4-rewriter-stack-set-q4kgpu! stack tenc ar min-b: 3 max-b: 64))
                                      ar)))))
                         (and (q4kgpu-weight-arena? a) #t))))
           (lw-floor (lightweight-accel-floor-ram-mb floor-ram-mb))
           (g-cnt    (if prog (length (super-topm-discover-global-layers prog)) 0))
           (est-env  (if (fx> g-cnt 0) (fx* g-cnt 4) 0))
           (admit-cs (and prog
                          (not skip-cs32?)
                          (certified-attention-upgrade-admissible?
                            g-cnt (and (certified-super32-bank? st.certified-super32) #t)
                            active-turns #t avail-ram-mb est-env lw-floor)))
           (cs-ok?   (if (not admit-cs)
                       #f
                       (with-catch
                         (lambda (e)
                           (display "[c4-stack] deferred certified-super32 upgrade skipped: " (host-console-error-port))
                           (display-exception e (host-console-error-port))
                           #f)
                         (lambda ()
                           (let ((cb (certified-super32-bank-discover! prog certificate: ZeroUlpExactCert.)))
                             (if (and (certified-super32-bank? cb)
                                      (fx> (vector-length (certified-super32-bank-layers cb)) 0))
                               (begin (c4-rewriter-stack-set-certified-super32! stack tenc cb) #t)
                               (begin (when (certified-super32-bank? cb) (certified-super32-bank-free! cb)) #f)))))))
           (has-holo? (and (holographic-router-tap? st.holographic-tap)
                           (holographic-moe-corouter? st.holographic-moe-cr)))
           (pw-moe?   (graph-tape-has-range-submit-hook? tenc))
           (admit-hm  (and prog
                           (wave-gov-holographic-moe-admissible?
                             has-moe? pw-moe? has-holo? active-turns avail-ram-mb lw-floor 8192)))
           (hm-ok?    (if (not admit-hm)
                        #f
                        (with-catch
                          (lambda (e)
                            (display "[c4-stack] deferred holographic-moe attach skipped: " (host-console-error-port))
                            (display-exception e (host-console-error-port))
                            #f)
                          (lambda ()
                            (let* ((tap (holographic-router-tap-discover! prog))
                                   (cr  (holographic-moe-corouter-discover!
                                          prog certificate: ZeroUlpExactCert.
                                          spine-rows: 1 slc-ring-enabled?: #t))
                                   (tot (fx+ (if (holographic-router-tap? tap) (holographic-router-tap-tap-buf-bytes tap) 0)
                                             (if (holographic-moe-corouter? cr) (holographic-moe-corouter-mask-buf-bytes cr) 0))))
                              (if (and (holographic-router-tap? tap) (holographic-router-tap-supported? tap)
                                       (holographic-moe-corouter? cr) (holographic-moe-corouter-supported? cr)
                                       (wave-gov-holographic-moe-admissible?
                                         has-moe? pw-moe? has-holo? active-turns avail-ram-mb lw-floor tot))
                                (begin
                                  (set! st.holographic-tap tap)
                                  (set! st.holographic-moe-cr cr)
                                  (c4-rewriter-stack-sync! stack tenc)
                                  #t)
                                (begin
                                  (when (holographic-router-tap? tap) (holographic-router-tap-free! tap))
                                  (when (holographic-moe-corouter? cr) (holographic-moe-corouter-free! cr))
                                  #f))))))))
      (or q4-ok? q4k-ok? cs-ok? hm-ok?))))

;; Deterministic owned-GPU teardown BEFORE `model-session-close!` (`Theorem FDLS-8` & `RWH-7`).
(def (c4-rewriter-stack-free-owned! (stack : c4-rewriter-stack)
                                    (tenc-opt #f)) => :void
  (using (st stack :- c4-rewriter-stack)
    (let ((pvm  st.pvm-bank)
          (mimo st.mimo-flash-bank)
          (cs32 st.certified-super32)
          (les  st.logit-entropy-sens)
          (htap st.holographic-tap)
          (hcr  st.holographic-moe-cr)
          (q4   (and (vector? st.q4gpu-entry) (vector-ref (:- st.q4gpu-entry :vector) 0)))
          (q4k  (and (vector? st.q4kgpu-entry) (vector-ref (:- st.q4kgpu-entry :vector) 0))))
      (set! st.superstage-bank #f)
      (set! st.q4gpu-entry #f)
      (set! st.q4kgpu-entry #f)
      (set! st.pvm-bank #f)
      (set! st.mimo-flash-bank #f)
      (set! st.certified-super32 #f)
      (set! st.logit-entropy-sens #f)
      (set! st.holographic-tap #f)
      (set! st.holographic-moe-cr #f)
      (when (graph-tape-encoder? tenc-opt)
        (c4-rewriter-stack-sync! stack (:- tenc-opt graph-tape-encoder)))
      (when (holographic-router-tap? htap)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (holographic-router-tap-free! (:- htap holographic-router-tap)))))
      (when (holographic-moe-corouter? hcr)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (holographic-moe-corouter-free! (:- hcr holographic-moe-corouter)))))
      (when (certified-super32-bank? cs32)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (certified-super32-bank-free! (:- cs32 certified-super32-bank)))))
      (when (logit-entropy-sensor? les)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (logit-entropy-sensor-free! (:- les logit-entropy-sensor)))))
      (when (persistent-megakernel-bank? pvm)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (persistent-megakernel-bank-free! (:- pvm persistent-megakernel-bank)))))
      (when (mimo-flash-bank? mimo)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (mimo-flash-bank-free! (:- mimo mimo-flash-bank)))))
      (when (q4gpu-weight-arena? q4)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (q4gpu-arena-free! (:- q4 q4gpu-weight-arena)))))
      (when (q4kgpu-weight-arena? q4k)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (q4kgpu-arena-free! (:- q4k q4kgpu-weight-arena)))))))
  (void))

(def (c4-rewriter-stack-set-q4gpu! (stack : c4-rewriter-stack)
                                   (tenc : graph-tape-encoder)
                                   arena
                                   mode:  (mode : :symbol := 'pareto-f32)
                                   min-b: (min-b : :fixnum := 1)
                                   max-b: (max-b : :fixnum := 64)) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.q4gpu-entry
      (if (q4gpu-weight-arena? arena)
        (vector arena mode min-b max-b)
        #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-q4kgpu! (stack : c4-rewriter-stack)
                                    (tenc : graph-tape-encoder)
                                    arena
                                    min-b: (min-b : :fixnum := 3)
                                    max-b: (max-b : :fixnum := 64)) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.q4kgpu-entry
      (if (q4kgpu-weight-arena? arena)
        (vector arena min-b max-b)
        #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-pvm! (stack : c4-rewriter-stack)
                                 (tenc : graph-tape-encoder)
                                 bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.pvm-bank (if (persistent-megakernel-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-super32! (stack : c4-rewriter-stack)
                                     (tenc : graph-tape-encoder)
                                     bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.super32-bank (if (super32-layer-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-mimo-flash! (stack : c4-rewriter-stack)
                                        (tenc : graph-tape-encoder)
                                        bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.mimo-flash-bank (if (mimo-flash-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-super-topm! (stack : c4-rewriter-stack)
                                        (tenc : graph-tape-encoder)
                                        bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.super-topm-bank (if (super-topm-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-mimo-sparse-topm! (stack : c4-rewriter-stack)
                                              (tenc : graph-tape-encoder)
                                              bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.mimo-sparse-topm (if (mimo-sparse-topm-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-certified-super32! (stack : c4-rewriter-stack)
                                               (tenc : graph-tape-encoder)
                                               bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.certified-super32 (if (certified-super32-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-holographic-tap! (stack : c4-rewriter-stack)
                                             (tenc : graph-tape-encoder)
                                             tap) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.holographic-tap (if (holographic-router-tap? tap) tap #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-holographic-moe-corouter! (stack : c4-rewriter-stack)
                                                      (tenc : graph-tape-encoder)
                                                      cr) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.holographic-moe-cr (if (holographic-moe-corouter? cr) cr #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-logit-entropy-sensor! (stack : c4-rewriter-stack)
                                                  (tenc : graph-tape-encoder)
                                                  sens) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.logit-entropy-sens (if (logit-entropy-sensor? sens) sens #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-q4gpu-arena (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (vector? st.q4gpu-entry) (vector-ref (:- st.q4gpu-entry :vector) 0))))

(def (c4-rewriter-stack-active-mimo-flash (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (mimo-flash-bank? st.mimo-flash-bank)
         (not (mimo-flash-bank-freed? (:- st.mimo-flash-bank mimo-flash-bank)))
         st.mimo-flash-bank)))

(def (c4-rewriter-stack-active-mimo-sparse-topm (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (mimo-sparse-topm-bank? st.mimo-sparse-topm)
         (not (mimo-sparse-topm-bank-freed? (:- st.mimo-sparse-topm mimo-sparse-topm-bank)))
         st.mimo-sparse-topm)))

(def (c4-rewriter-stack-active-certified-super32 (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (certified-super32-bank? st.certified-super32)
         (not (certified-super32-bank-freed? (:- st.certified-super32 certified-super32-bank)))
         st.certified-super32)))

(def (c4-rewriter-stack-active-holographic-tap (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (holographic-router-tap? st.holographic-tap)
         (not (holographic-router-tap-freed? (:- st.holographic-tap holographic-router-tap)))
         st.holographic-tap)))

(def (c4-rewriter-stack-active-holographic-moe-corouter (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (holographic-moe-corouter? st.holographic-moe-cr)
         (not (holographic-moe-corouter-freed? (:- st.holographic-moe-cr holographic-moe-corouter)))
         st.holographic-moe-cr)))

(def (c4-rewriter-stack-active-logit-entropy-sensor (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (logit-entropy-sensor? st.logit-entropy-sens)
         (not (logit-entropy-sensor-freed? (:- st.logit-entropy-sens logit-entropy-sensor)))
         st.logit-entropy-sens)))

;; Declarative SSOT predicate (`FullKvPrefillAndLiveMconeHandoffSafety.lean`):
;; returns `#t` iff ANY active unfreed full-KV attention accelerator is attached
;; onto `stack`, requiring uncompacted full-KV prefill (`oopp-compacted? == #f`).
(def (c4-rewriter-stack-requires-full-kv? (stack : c4-rewriter-stack)) => :boolean
  (using (st stack :- c4-rewriter-stack)
    (and (or (c4-rewriter-stack-active-certified-super32 stack)
             (c4-rewriter-stack-active-mimo-sparse-topm stack)
             (c4-rewriter-stack-active-mimo-flash stack)
             (and (super-topm-bank? st.super-topm-bank)
                  (not (super-topm-bank-freed? (:- st.super-topm-bank super-topm-bank))))
             (super32-layer-bank? st.super32-bank))
         #t)))

;; Zero-bleed turn/tenant reset hook (`DyadicWideWaveAndSlcLifecycleSafety.lean`
;; Theorem DW-5a & `[RED-NEG-DW-6]`): clears the 2-wave rolling SLC ring whenever
;; `HolographicMoeCoRouter.` is attached so no prior turn's experts bleed forward.
(def (c4-rewriter-stack-on-turn-reset! (stack : c4-rewriter-stack)) => :boolean
  (let ((cr (c4-rewriter-stack-active-holographic-moe-corouter stack)))
    (if cr
      (begin
        (holographic-moe-corouter-clear-slc-ring! (:- cr holographic-moe-corouter))
        #t)
      #f)))

;; Post-prefill closed-loop hologram sync (`DyadicWideWaveAndSlcLifecycleSafety.lean`
;; Theorem DW-5b + `Theorem ZM-1b`): reads Plane 0 holographic router coordinates
;; from `HolographicRouterTap.` and uploads them into `HolographicMoeCoRouter.`
;; (which updates `16 B` GPU `ctrl_buf` in-place with ZERO tape invalidation so
;; Law 21 prewarmed tapes remain 100% resident across all live turns).
(def (c4-rewriter-stack-sync-hologram-after-prefill!
       (stack : c4-rewriter-stack)
       (tenc : graph-tape-encoder)) => :fixnum
  (let ((tap (c4-rewriter-stack-active-holographic-tap stack))
        (cr  (c4-rewriter-stack-active-holographic-moe-corouter stack)))
    (if (and tap cr)
      (let ((coords (holographic-router-tap-read-coords! (:- tap holographic-router-tap))))
        (if (pair? coords)
          (holographic-moe-corouter-upload-coords! (:- cr holographic-moe-corouter) coords)
          0))
      0)))

(def (c4-rewriter-stack-active-layers (stack : c4-rewriter-stack)) => :list
  (using (st stack :- c4-rewriter-stack)
    (let ((acc '()))
      (when st.external-prev (set! acc (cons 'caller-external acc)))
      (when (superstage-fusion-bank? st.superstage-bank) (set! acc (cons 'superstage-fusion acc)))
      (when (vector? st.q4gpu-entry) (set! acc (cons 'q4gpu-arena acc)))
      (when (vector? st.q4kgpu-entry) (set! acc (cons 'q4kgpu-arena acc)))
      (when (persistent-megakernel-bank? st.pvm-bank) (set! acc (cons 'persistent-megakernel acc)))
      (when (super32-layer-bank? st.super32-bank) (set! acc (cons 'super32 acc)))
      (when (mimo-flash-bank? st.mimo-flash-bank) (set! acc (cons 'mimo-flash acc)))
      (when (super-topm-bank? st.super-topm-bank) (set! acc (cons 'super-topm acc)))
      (when (mimo-sparse-topm-bank? st.mimo-sparse-topm) (set! acc (cons 'mimo-sparse-topm acc)))
      (when (certified-super32-bank? st.certified-super32) (set! acc (cons 'certified-super32 acc)))
      (when (holographic-moe-corouter? st.holographic-moe-cr) (set! acc (cons 'holographic-moe-corouter acc)))
      (when (holographic-router-tap? st.holographic-tap) (set! acc (cons 'holographic-router-tap acc)))
      (when (logit-entropy-sensor? st.logit-entropy-sens) (set! acc (cons 'logit-entropy-sensor acc)))
      acc)))

;; Temporarily suspend ONLY the `persistent-megakernel` layer while preserving
;; `super32`, `q4gpu-arena`, and `caller-external` in canonical C4 order
;; (Lean Theorem 9 `c4_stack_autotune_baseline_preserves_siblings`).
(def (c4-rewriter-stack-with-pvm-suspended (stack : c4-rewriter-stack)
                                           (tenc : graph-tape-encoder)
                                           thunk)
  (using (st stack :- c4-rewriter-stack)
    (let ((saved st.pvm-bank))
      (dynamic-wind
        (lambda ()
          (set! st.pvm-bank #f)
          (c4-rewriter-stack-sync! stack tenc))
        thunk
        (lambda ()
          (set! st.pvm-bank saved)
          (c4-rewriter-stack-sync! stack tenc))))))

(.def (C4RewriterStack. self [AlgorithmEngineBase.])
  feature-name:        'declarative-c4-rewriter-stack
  implementation-name: 'canonical-super32-pvm-q4gpu-c4-stack
  zero-ulp-exact?:     #t
  create:              create-c4-rewriter-stack
  sync!:               c4-rewriter-stack-sync!
  requires-full-kv?:   c4-rewriter-stack-requires-full-kv?
  on-turn-reset!:      c4-rewriter-stack-on-turn-reset!
  sync-hologram!:      c4-rewriter-stack-sync-hologram-after-prefill!
  active-layers:       c4-rewriter-stack-active-layers)

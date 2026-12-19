;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/frontier-governance/depth-exit
;;; Feature:   Ninth Still-Slab Frontier Engine Live Coupling: Margin-Certified
;;;            Depth-Adaptive Early-Exit (`mcde-store`) coupled with SEV root
;;;            verification, triple-epoch silicon tile fusion (`esjs-store`),
;;;            dual-epoch bijective semantic residual packing (`srt-store`),
;;;            seqlock online Lipschitz profile calibration, and atomic shutdown
;;;            fencing.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        "core.ss")

(export
  frontier-certify-depth-exit-slab!
  frontier-certify-depth-exit-via-sev!
  frontier-depth-exit-and-fuse-silicon!
  frontier-depth-exit-and-pack-residual!
  frontier-calibrate-depth-profile!
  frontier-depth-exit-telemetry)

(def (%frontier-motif-blocked? (coord : frontier-governance-coord)
                               (motif-key : :fixnum)) => :boolean
  (if (and (fx>= motif-key 0) (fx< motif-key +frontier-direct-motif-cap+))
    (cccr-forbidden-fast? (frontier-governance-coord-cccr-engine coord) motif-key)
    (let ((slot (%frontier-lookup-motif-slot coord motif-key #f)))
      (and (fx>= slot 0)
           (cccr-forbidden-fast? (frontier-governance-coord-cccr-engine coord) slot)))))

;; Single-layer Still-Slab `mcde-certify-and-record!` fenced against shutdown,
;; optional refuted-motif key, and negative/out-of-range check or slice budgets.
;; Returns `(values ok? status saved-layers saved-bytes)`.
(def (frontier-certify-depth-exit-slab! (coord : frontier-governance-coord)
                                        (layer : :fixnum)
                                        (z-top : :fixnum)
                                        (z-second : :fixnum)
                                        (check-us : :fixnum := 15)
                                        (slice-us : :fixnum := 1200)
                                        (motif-key : :fixnum := -1))
  (cond
    ((frontier-governance-closed? coord)
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (values #f 'reject-closed 0 0))
    ((or (fx< check-us 0) (fx<= slice-us 0) (fx> slice-us +frontier-max-vsync-us+))
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (values #f 'reject-invalid-budget 0 0))
    ((and (fx>= motif-key 0) (%frontier-motif-blocked? coord motif-key))
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (atomic-fxbox-fetch-add! (frontier-governance-coord-unsat-cache-blocks coord) 1)
     (values #f 'reject-refuted-motif 0 0))
    (else
     (let-values (((ok? status saved-l saved-b)
                   (mcde-certify-and-record!
                     (frontier-governance-coord-mcde-engine coord)
                     layer z-top z-second check-us slice-us)))
       (if ok?
         (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exits-cert coord) 1)
         (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1))
       (values ok? status saved-l saved-b)))))

;; SEV-gated Still-Slab depth-exit certification (`mcde-certify-via-sev!`),
;; ensuring fast-verified state membership in the root TCB before early exit.
;; Returns `(values ok? status saved-layers saved-bytes)`.
(def (frontier-certify-depth-exit-via-sev! (coord : frontier-governance-coord)
                                           (state-id : :fixnum)
                                           (layer : :fixnum)
                                           (z-top : :fixnum)
                                           (z-second : :fixnum)
                                           (check-us : :fixnum := 15)
                                           (slice-us : :fixnum := 1200))
  (cond
    ((frontier-governance-closed? coord)
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (values #f 'reject-closed 0 0))
    ((or (fx< check-us 0) (fx<= slice-us 0) (fx> slice-us +frontier-max-vsync-us+))
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (values #f 'reject-invalid-budget 0 0))
    (else
     (let-values (((ok? status saved-l saved-b)
                   (mcde-certify-via-sev!
                     (frontier-governance-coord-mcde-engine coord)
                     (frontier-governance-coord-sev-engine coord)
                     state-id layer z-top z-second check-us slice-us)))
       (if ok?
         (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exits-cert coord) 1)
         (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1))
       (values ok? status saved-l saved-b)))))

;; Triple-epoch silicon-fence gated MCDE + ESJS prefix fusion (`mcde-exit-and-fuse-prefix!`).
;; Strictly verifies under `mu` that the coordinator is open, the silicon fence is
;; open, and `(cert-graph-epoch, cert-rewind-epoch, cert-godelian-epoch)` match live
;; epochs before invoking the Still-Slab scan + tile execution.
;; Returns `(values ok? status exit-layer saved-bytes)`.
(def (frontier-depth-exit-and-fuse-silicon! (coord : frontier-governance-coord)
                                            (kernel-slot : :fixnum)
                                            (logits-pairs : :s64vector)
                                            (start-layer : :fixnum)
                                            (check-us : :fixnum)
                                            (slice-us : :fixnum)
                                            (tile-buf : :s64vector))
  (cond
    ((frontier-governance-closed? coord)
     (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1)
     (values #f 'reject-closed -1 0))
    ((or (fx< check-us 0) (fx<= slice-us 0) (fx> slice-us +frontier-max-vsync-us+))
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (values #f 'reject-invalid-budget -1 0))
    (else
     (with-frontier-lock (frontier-governance-coord-mu coord)
       (if (frontier-governance-closed? coord)
         (begin
           (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1)
           (values #f 'reject-closed -1 0))
         (let ((gep  (frontier-graph-epoch coord))
               (rep  (frontier-rewind-epoch coord))
               (ggep (frontier-godelian-epoch coord)))
           (if (and (frontier-governance-coord-silicon-fence-open? coord)
                    (fx= (frontier-governance-coord-cert-graph-epoch coord) gep)
                    (fx= (frontier-governance-coord-cert-rewind-epoch coord) rep)
                    (fx= (frontier-governance-coord-cert-godelian-epoch coord) ggep))
             (let-values (((ok? status exit-l saved-b)
                           (mcde-exit-and-fuse-prefix!
                             (frontier-governance-coord-mcde-engine coord)
                             (frontier-governance-coord-esjs-engine coord)
                             kernel-slot logits-pairs start-layer check-us slice-us tile-buf)))
               (if ok?
                 (begin
                   (atomic-fxbox-fetch-add! (frontier-governance-coord-silicon-executed coord) 1)
                   (when (eq? status 'fused-prefix-early-exit)
                     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exits-cert coord) 1)))
                 (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1))
               (values ok? status exit-l saved-b))
             (begin
               (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1)
               (values #f 'reject-stale-silicon-fence -1 0)))))))))

;; Dual-epoch gated MCDE + SRT bijective semantic residual packing
;; (`mcde-exit-and-pack-residual!`). Rejects closed coordinators, invalid budgets,
;; or drifted `(req-graph-ep, req-rewind-ep)`.
;; Returns `(values ok? status exit-layer saved-bytes)`.
(def (frontier-depth-exit-and-pack-residual! (coord : frontier-governance-coord)
                                             (req-graph-ep : :fixnum)
                                             (req-rewind-ep : :fixnum)
                                             (logits-pairs : :s64vector)
                                             (start-layer : :fixnum)
                                             (check-us : :fixnum)
                                             (slice-us : :fixnum)
                                             (raw-in : :t)
                                             (res-in : :t)
                                             (proof-bits : :fixnum := +SRT-DEFAULT-PROOF-BITS+)
                                             (lane-res-bits : :fixnum := +SRT-DEFAULT-LANE-RES-BITS+)
                                             (raw-bits : :fixnum := +SRT-DEFAULT-RAW-BITS+)
                                             (energy-pj : :fixnum := +SRT-DEFAULT-ENERGY-PJ+))
  (cond
    ((frontier-governance-closed? coord)
     (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1)
     (values #f 'reject-closed -1 0))
    ((or (fx< check-us 0) (fx<= slice-us 0) (fx> slice-us +frontier-max-vsync-us+))
     (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
     (values #f 'reject-invalid-budget -1 0))
    (else
     (with-frontier-lock (frontier-governance-coord-mu coord)
       (cond
         ((frontier-governance-closed? coord)
          (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1)
          (values #f 'reject-closed -1 0))
         ((not (and (fx= req-graph-ep (frontier-graph-epoch coord))
                    (fx= req-rewind-ep (frontier-rewind-epoch coord))))
          (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1)
          (values #f 'reject-stale-residual-epoch -1 0))
         (else
          (let-values (((ok? status exit-l saved-b)
                        (mcde-exit-and-pack-residual!
                          (frontier-governance-coord-mcde-engine coord)
                          (frontier-governance-coord-srt-engine coord)
                          logits-pairs start-layer check-us slice-us
                          raw-in res-in proof-bits lane-res-bits raw-bits energy-pj)))
            (if ok?
              (begin
                (atomic-fxbox-fetch-add! (frontier-governance-coord-residuals-admitted coord) 1)
                (when (eq? status 'early-exit-residual-packed)
                  (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exits-cert coord) 1)))
              (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1))
            (values ok? status exit-l saved-b))))))))

;; Closed-fenced online Lipschitz profile calibration (`mcde-calibrate-profile!`)
;; with monotonic `mcde-profile-epoch-b` advance.
;; Returns `(values ok? status profile-epoch)`.
(def (frontier-calibrate-depth-profile! (coord : frontier-governance-coord)
                                        (new-lip-v : :s64vector)
                                        (new-rec-v : :s64vector))
  (if (frontier-governance-closed? coord)
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
      (values #f 'reject-closed (frontier-mcde-profile-epoch coord)))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        (begin
          (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
          (values #f 'reject-closed (frontier-mcde-profile-epoch coord)))
        (let-values (((ok? status _slab-ep)
                      (mcde-calibrate-profile!
                        (frontier-governance-coord-mcde-engine coord)
                        new-lip-v new-rec-v)))
          (if ok?
            (let ((next-ep (fx+ (atomic-fxbox-fetch-add!
                                  (frontier-governance-coord-mcde-profile-epoch-b coord)
                                  1 (memory-order acquire-release))
                                1)))
              (values #t status next-ep))
            (begin
              (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exit-blocks coord) 1)
              (values #f status (frontier-mcde-profile-epoch coord)))))))))

;; Wait-free MCDE + frontier depth-exit telemetry snapshot.
(def (frontier-depth-exit-telemetry (coord : frontier-governance-coord)) => :list
  (let ((mcde (frontier-governance-coord-mcde-engine coord)))
    (append
      (list (cons 'mcde-profile-epoch (frontier-mcde-profile-epoch coord))
            (cons 'depth-exit-blocks  (atomic-fxbox-ref (frontier-governance-coord-depth-exit-blocks coord) (memory-order acquire)))
            (cons 'closed?            (frontier-governance-closed? coord)))
      (mcde-telemetry mcde))))

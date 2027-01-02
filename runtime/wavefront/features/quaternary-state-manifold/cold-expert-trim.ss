;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/cold-expert-trim
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Adaptive Post-Harvest
;;;            Cold-Expert `MADV_DONTNEED` Page-Trim Governor (`CHF-1`, `AFG-1`, `AFG-2`).
;;;
;;; Strictly ZERO new C11/Metal primitives: reuses wait-free interior-page
;;; `gpu-prog-evict-file-range!` (`MADV_DONTNEED`) and optional single-writer
;;; `layer-prefetch-actor-enqueue-evict!` (`0 ms` critical-path blocking under
;;; calm pressure, with immediate synchronous escalation under `vm_pressure >= 1`
;;; or `rss >= rss_soft_cap_mib`). `< 250 LOC`, zero hardcoded model constants.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-process-rss-kb
                 host-hw-vm-pressure-level)
        (only-in "../../gguf-mmap-store.ss"
                 gguf-mmap-store-has-tensor?
                 gguf-mmap-store-tensor-span)
        (only-in "../../device-program.ss"
                 gpu-program-store
                 gpu-prog-evict-file-range!)
        (only-in "../../layer-residency-pipeline.ss"
                 layer-prefetch-actor?
                 layer-prefetch-actor-enqueue-evict!
                 layer-prefetch-actor-drain-evicts!)
        "./func.ss"
        "./async-trim-policy.ss")

(export
  (struct-out cold-expert-trim-report)
  (struct-out cold-expert-trim-governor)
  gpu-prog-collect-moe-expert-spans
  create-cold-expert-trim-governor
  cold-expert-trim-governor-after-harvest!
  cold-expert-trim-governor-drain!
  cold-expert-trim-governor-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cold-expert-trim-report
  ((action-code    : :fixnum)   ; 0=no-trim, 1=sync-normal, 2=sync-urgent, 3=async-strided
   (spans-evicted  : :fixnum)
   (bytes-advised  : :integer)
   (rss-before-mib : :fixnum)
   (rss-after-mib  : :fixnum)
   (vm-pressure    : :fixnum))
  id: tao3k/kontinuum#cold-expert-trim-report
  final: #t)

(defstruct cold-expert-trim-governor
  (prog
   (expert-spans        : :list)
   (is-moe?             : :boolean)
   (trim-cadence        : :fixnum)
   (rss-soft-cap-mib    : :fixnum)
   (stride-k            : :fixnum)
   prefetch-actor
   (epoch-idx-af        : AtomicFxBox)
   (verifies-since-af   : AtomicFxBox)
   (trims-exec-af       : AtomicFxBox)
   (async-trims-af      : AtomicFxBox)
   (sync-trims-af       : AtomicFxBox)
   (urgent-trims-af     : AtomicFxBox)
   (spans-evicted-af    : AtomicFxBox)
   (bytes-advised-mb-af : AtomicFxBox)
   (last-delta-mib-af   : AtomicFxBox)
   (rss-mib-fn          : :procedure)
   (vm-pressure-fn      : :procedure)
   (evict-range-fn      : :procedure))
  id: tao3k/kontinuum#cold-expert-trim-governor
  final: #t)

(def %moe-expert-suffixes
  '(".ffn_gate_exps.weight"
    ".ffn_up_exps.weight"
    ".ffn_down_exps.weight"
    ".ffn_gate_up_exps.weight"))

;; Adaptively discover all sparse MoE expert tensor byte spans from a compiled
;; `gpu-program`'s GGUF store (zero hardcoded layer counts or model families).
;; Leaves dense attention, norms, embeddings, and LM-head untouched.
(def (gpu-prog-collect-moe-expert-spans
       prog (max-layers-scan : :fixnum := 256)) => :list
  (let ((store (and prog (gpu-program-store prog))))
    (if (not store)
      '()
      (let lp ((l 0) (empty-streak 0) (acc '()))
        (if (or (fx>= l max-layers-scan) (and (fx>= l 4) (fx>= empty-streak 4)))
          (reverse acc)
          (let* ((pfx   (string-append "blk." (number->string l)))
                 (has-l (or (gguf-mmap-store-has-tensor? store (string-append pfx ".attn_norm.weight"))
                            (gguf-mmap-store-has-tensor? store (string-append pfx ".ffn_norm.weight")))))
            (let slp ((sxs %moe-expert-suffixes) (found-any? #f) (cur acc))
              (if (null? sxs)
                (lp (fx+ l 1)
                    (if (or has-l found-any?) 0 (fx+ empty-streak 1))
                    cur)
                (let ((tname (string-append pfx (:- (car sxs) :string))))
                  (if (gguf-mmap-store-has-tensor? store tname)
                    (let-values (((path off _gt nb) (gguf-mmap-store-tensor-span store tname)))
                      (if (and (string? path) (> nb 0))
                        (slp (cdr sxs) #t (cons (vector path off nb) cur))
                        (slp (cdr sxs) found-any? cur)))
                    (slp (cdr sxs) found-any? cur)))))))))))

;; Create an adaptive `CHF-1` / `AFG-1` / `AFG-2` post-harvest cold-expert governor.
(def (create-cold-expert-trim-governor
       prog
       trim-cadence:     (cadence : :fixnum := 1)
       rss-soft-cap-mib: (soft-cap : :fixnum := 3072)
       stride-k:         (stride-k : :fixnum := 1)
       prefetch-actor:   (actor-opt : :t := #f)
       expert-spans:     (spans-opt : :t := #f)
       rss-mib-fn:       (rss-fn : :t := #f)
       vm-pressure-fn:   (pr-fn  : :t := #f)
       evict-range-fn:   (ev-fn  : :t := #f)) => cold-expert-trim-governor
  (let* ((spans   (if (list? spans-opt) spans-opt (gpu-prog-collect-moe-expert-spans prog)))
         (is-moe? (pair? spans))
         (eff-k   (fxmax 1 (fxmin 8 stride-k)))
         (actor   (if (layer-prefetch-actor? actor-opt) actor-opt #f))
         (do-rss  (if (procedure? rss-fn) rss-fn (lambda () (fxquotient (:- (host-process-rss-kb) :fixnum) 1024))))
         (do-pr   (if (procedure? pr-fn)  pr-fn  (lambda () (:- (host-hw-vm-pressure-level) :fixnum))))
         (do-ev   (if (procedure? ev-fn)  ev-fn
                    (lambda (path off nb) (gpu-prog-evict-file-range! prog path off nb)))))
    (make-cold-expert-trim-governor
      prog spans is-moe? (fxmax 1 cadence) (fxmax 256 soft-cap) eff-k actor
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      do-rss do-pr do-ev)))

(def (%evict-span-list! (g : cold-expert-trim-governor) (targets : :list) (rss0 : :fixnum))
  (let ((ev-cnt 0)
        (ev-bytes 0))
    (for-each
      (lambda (sp)
        (let* ((path (vector-ref sp 0))
               (off  (vector-ref sp 1))
               (nb   (vector-ref sp 2))
               (rc   ((cold-expert-trim-governor-evict-range-fn g) path off nb)))
          (when (and (fixnum? rc) (fx= (:- rc :fixnum) 0))
            (set! ev-cnt (fx+ ev-cnt 1))
            (set! ev-bytes (+ ev-bytes nb)))))
      targets)
    (atomic-fxbox-fetch-add! (cold-expert-trim-governor-spans-evicted-af g) ev-cnt (memory-order relaxed))
    (let* ((adv-mib (:- (quotient ev-bytes (* 1024 1024)) :fixnum))
           (rss1    (:- ((cold-expert-trim-governor-rss-mib-fn g)) :fixnum))
           (delta   (fx- rss0 rss1)))
      (when (fx> adv-mib 0)
        (atomic-fxbox-fetch-add! (cold-expert-trim-governor-bytes-advised-mb-af g) adv-mib (memory-order relaxed)))
      (atomic-fxbox-set! (cold-expert-trim-governor-last-delta-mib-af g) delta (memory-order release))
      (values ev-cnt ev-bytes rss1))))

(def (%sum-span-bytes (targets : :list)) => :integer
  (let lp ((xs targets) (acc 0))
    (if (null? xs) acc (lp (cdr xs) (+ acc (vector-ref (car xs) 2))))))

;; Record completed inter-wave harvest verifications and execute `MADV_DONTNEED`
;; reclamation strictly gated by `CHF-1`, `AFG-1` (async vs sync urgent), and
;; `AFG-2` (rotating stride window under calm pressure, 100% under urgent pressure).
(def (cold-expert-trim-governor-after-harvest!
       (gov : cold-expert-trim-governor)
       verifies-added:      (n-add : :fixnum := 1)
       active-decode-wave?: (active-wave? : :boolean := #f)) => cold-expert-trim-report
  (using (g gov :- cold-expert-trim-governor)
    (let* ((done     (if (fx> n-add 0)
                       (fx+ n-add (:- (atomic-fxbox-fetch-add! g.verifies-since-af n-add (memory-order acquire-release)) :fixnum))
                       (:- (atomic-fxbox-ref g.verifies-since-af (memory-order acquire)) :fixnum)))
           (rss0     (:- (g.rss-mib-fn) :fixnum))
           (vmp      (:- (g.vm-pressure-fn) :fixnum))
           (base-act (cold-expert-trim-action
                       g.is-moe? active-wave? done g.trim-cadence rss0 g.rss-soft-cap-mib vmp))
           (has-act? (layer-prefetch-actor? g.prefetch-actor))
           (mode     (cold-expert-trim-dispatch-mode base-act has-act? vmp rss0 g.rss-soft-cap-mib)))
      (if (fx<= mode 0)
        (make-cold-expert-trim-report 0 0 0 rss0 rss0 vmp)
        (let* ((urgent? (fx= mode 2))
               (ep      (:- (atomic-fxbox-fetch-add! g.epoch-idx-af 1 (memory-order acquire-release)) :fixnum))
               (targets (cold-expert-stride-select-spans g.expert-spans g.stride-k ep urgent?)))
          (atomic-fxbox-set! g.verifies-since-af 0 (memory-order release))
          (atomic-fxbox-fetch-add! g.trims-exec-af 1 (memory-order acquire-release))
          (if (fx= mode 3)
            (let ((enq? (layer-prefetch-actor-enqueue-evict!
                          g.prefetch-actor
                          (lambda () (%evict-span-list! g targets rss0)))))
              (if enq?
                (begin
                  (atomic-fxbox-fetch-add! g.async-trims-af 1 (memory-order acquire-release))
                  (make-cold-expert-trim-report 3 (length targets) (%sum-span-bytes targets) rss0 rss0 vmp))
                (begin
                  (atomic-fxbox-fetch-add! g.sync-trims-af 1 (memory-order acquire-release))
                  (let-values (((ev-cnt ev-bytes rss1) (%evict-span-list! g targets rss0)))
                    (make-cold-expert-trim-report 1 ev-cnt ev-bytes rss0 rss1 vmp)))))
            (begin
              (atomic-fxbox-fetch-add! g.sync-trims-af 1 (memory-order acquire-release))
              (when urgent?
                (atomic-fxbox-fetch-add! g.urgent-trims-af 1 (memory-order acquire-release)))
              (let-values (((ev-cnt ev-bytes rss1) (%evict-span-list! g targets rss0)))
                (make-cold-expert-trim-report mode ev-cnt ev-bytes rss0 rss1 vmp)))))))))

;; Wait until all asynchronously enqueued cold-expert trims have drained.
(def (cold-expert-trim-governor-drain! (gov : cold-expert-trim-governor)) => :void
  (using (g gov :- cold-expert-trim-governor)
    (when (layer-prefetch-actor? g.prefetch-actor)
      (layer-prefetch-actor-drain-evicts! g.prefetch-actor)))
  (void))

(def (cold-expert-trim-governor-stats (gov : cold-expert-trim-governor)) => :list
  (using (g gov :- cold-expert-trim-governor)
    `((is-moe             . ,g.is-moe?)
      (expert-span-count  . ,(length g.expert-spans))
      (trim-cadence       . ,g.trim-cadence)
      (rss-soft-cap-mib   . ,g.rss-soft-cap-mib)
      (stride-k           . ,g.stride-k)
      (has-async-actor    . ,(layer-prefetch-actor? g.prefetch-actor))
      (verifies-pending   . ,(atomic-fxbox-ref g.verifies-since-af (memory-order acquire)))
      (trims-executed     . ,(atomic-fxbox-ref g.trims-exec-af (memory-order acquire)))
      (async-trims        . ,(atomic-fxbox-ref g.async-trims-af (memory-order acquire)))
      (sync-trims         . ,(atomic-fxbox-ref g.sync-trims-af (memory-order acquire)))
      (urgent-trims       . ,(atomic-fxbox-ref g.urgent-trims-af (memory-order acquire)))
      (spans-evicted      . ,(atomic-fxbox-ref g.spans-evicted-af (memory-order acquire)))
      (bytes-advised-mib  . ,(atomic-fxbox-ref g.bytes-advised-mb-af (memory-order acquire)))
      (last-rss-delta-mib . ,(atomic-fxbox-ref g.last-delta-mib-af (memory-order acquire))))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/cold-expert-trim
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Adaptive Post-Harvest
;;;            Cold-Expert `MADV_DONTNEED` Page-Trim Governor (`CHF-1`).
;;;
;;; Strictly ZERO new C11/Metal primitives: reuses wait-free interior-page
;;; `gpu-prog-evict-file-range!` (`MADV_DONTNEED`) exclusively on sparse MoE
;;; expert weight tensors while keeping dense attention/norm/LM-head hot.
;;; `< 180 LOC`, zero hardcoded model names or layer counts.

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
        "./func.ss")

(export
  (struct-out cold-expert-trim-report)
  (struct-out cold-expert-trim-governor)
  gpu-prog-collect-moe-expert-spans
  create-cold-expert-trim-governor
  cold-expert-trim-governor-after-harvest!
  cold-expert-trim-governor-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cold-expert-trim-report
  ((action-code    : :fixnum)   ; 0=no-trim, 1=normal-trim, 2=urgent-trim
   (spans-evicted  : :fixnum)
   (bytes-advised  : :integer)
   (rss-before-mib : :fixnum)
   (rss-after-mib  : :fixnum)
   (vm-pressure    : :fixnum))
  id: tao3k/kontinuum#cold-expert-trim-report
  final: #t)

(defstruct cold-expert-trim-governor
  (prog
   (expert-spans     : :list)
   (is-moe?          : :boolean)
   (trim-cadence     : :fixnum)
   (rss-soft-cap-mib : :fixnum)
   (verifies-since-af : AtomicFxBox)
   (trims-exec-af    : AtomicFxBox)
   (urgent-trims-af  : AtomicFxBox)
   (spans-evicted-af : AtomicFxBox)
   (bytes-advised-mb-af : AtomicFxBox)
   (last-delta-mib-af : AtomicFxBox)
   (rss-mib-fn       : :procedure)
   (vm-pressure-fn   : :procedure)
   (evict-range-fn   : :procedure))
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

;; Create an adaptive `CHF-1` post-harvest cold-expert `MADV_DONTNEED` governor.
(def (create-cold-expert-trim-governor
       prog
       trim-cadence:     (cadence : :fixnum := 1)
       rss-soft-cap-mib: (soft-cap : :fixnum := 3072)
       expert-spans:     (spans-opt : :t := #f)
       rss-mib-fn:       (rss-fn : :t := #f)
       vm-pressure-fn:   (pr-fn  : :t := #f)
       evict-range-fn:   (ev-fn  : :t := #f)) => cold-expert-trim-governor
  (let* ((spans   (if (list? spans-opt) spans-opt (gpu-prog-collect-moe-expert-spans prog)))
         (is-moe? (pair? spans))
         (do-rss  (if (procedure? rss-fn) rss-fn (lambda () (fxquotient (:- (host-process-rss-kb) :fixnum) 1024))))
         (do-pr   (if (procedure? pr-fn)  pr-fn  (lambda () (:- (host-hw-vm-pressure-level) :fixnum))))
         (do-ev   (if (procedure? ev-fn)  ev-fn
                    (lambda (path off nb) (gpu-prog-evict-file-range! prog path off nb)))))
    (make-cold-expert-trim-governor
      prog spans is-moe? (fxmax 1 cadence) (fxmax 256 soft-cap)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      do-rss do-pr do-ev)))

;; Record completed inter-wave harvest verifications and execute wait-free interior-page
;; `MADV_DONTNEED` reclamation on cold sparse MoE expert spans strictly gated by `CHF-1`.
(def (cold-expert-trim-governor-after-harvest!
       (gov : cold-expert-trim-governor)
       verifies-added:     (n-add : :fixnum := 1)
       active-decode-wave?: (active-wave? : :boolean := #f)) => cold-expert-trim-report
  (using (g gov :- cold-expert-trim-governor)
    (let* ((done   (if (fx> n-add 0)
                     (fx+ n-add (:- (atomic-fxbox-fetch-add! g.verifies-since-af n-add (memory-order acquire-release)) :fixnum))
                     (:- (atomic-fxbox-ref g.verifies-since-af (memory-order acquire)) :fixnum)))
           (rss0   (:- (g.rss-mib-fn) :fixnum))
           (vmp    (:- (g.vm-pressure-fn) :fixnum))
           (act    (cold-expert-trim-action
                     g.is-moe? active-wave? done g.trim-cadence rss0 g.rss-soft-cap-mib vmp)))
      (if (fx<= act 0)
        (make-cold-expert-trim-report 0 0 0 rss0 rss0 vmp)
        (let ((ev-cnt 0)
              (ev-bytes 0))
          (for-each
            (lambda (sp)
              (let* ((path (vector-ref sp 0))
                     (off  (vector-ref sp 1))
                     (nb   (vector-ref sp 2))
                     (rc   (g.evict-range-fn path off nb)))
                (when (and (fixnum? rc) (fx= (:- rc :fixnum) 0))
                  (set! ev-cnt (fx+ ev-cnt 1))
                  (set! ev-bytes (+ ev-bytes nb)))))
            g.expert-spans)
          (atomic-fxbox-set! g.verifies-since-af 0 (memory-order release))
          (atomic-fxbox-fetch-add! g.trims-exec-af 1 (memory-order acquire-release))
          (when (fx= act 2)
            (atomic-fxbox-fetch-add! g.urgent-trims-af 1 (memory-order acquire-release)))
          (atomic-fxbox-fetch-add! g.spans-evicted-af ev-cnt (memory-order relaxed))
          (let* ((adv-mib (:- (quotient ev-bytes (* 1024 1024)) :fixnum))
                 (rss1    (:- (g.rss-mib-fn) :fixnum))
                 (delta   (fx- rss0 rss1)))
            (when (fx> adv-mib 0)
              (atomic-fxbox-fetch-add! g.bytes-advised-mb-af adv-mib (memory-order relaxed)))
            (atomic-fxbox-set! g.last-delta-mib-af delta (memory-order release))
            (make-cold-expert-trim-report act ev-cnt ev-bytes rss0 rss1 vmp)))))))

(def (cold-expert-trim-governor-stats (gov : cold-expert-trim-governor)) => :list
  (using (g gov :- cold-expert-trim-governor)
    `((is-moe             . ,g.is-moe?)
      (expert-span-count  . ,(length g.expert-spans))
      (trim-cadence       . ,g.trim-cadence)
      (rss-soft-cap-mib   . ,g.rss-soft-cap-mib)
      (verifies-pending   . ,(atomic-fxbox-ref g.verifies-since-af (memory-order acquire)))
      (trims-executed     . ,(atomic-fxbox-ref g.trims-exec-af (memory-order acquire)))
      (urgent-trims       . ,(atomic-fxbox-ref g.urgent-trims-af (memory-order acquire)))
      (spans-evicted      . ,(atomic-fxbox-ref g.spans-evicted-af (memory-order acquire)))
      (bytes-advised-mib  . ,(atomic-fxbox-ref g.bytes-advised-mb-af (memory-order acquire)))
      (last-rss-delta-mib . ,(atomic-fxbox-ref g.last-delta-mib-af (memory-order acquire))))))

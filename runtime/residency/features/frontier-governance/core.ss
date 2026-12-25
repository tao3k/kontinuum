;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/frontier-governance/core
;;; Feature:   Core Still-Slab / Still-Bitset `frontier-governance-coord` state,
;;;            zero-closure `unwind-protect` locking, wait-free epoch readers,
;;;            exact-once atomic shutdown freeze, nine-engine live invariant
;;;            audit, and collision-free direct/overflow motif routing.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-fxbox-try-transition!)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit)

(export
  +frontier-direct-motif-cap+
  +frontier-total-motif-cap+
  +frontier-max-cones-bitmask+
  +frontier-max-vsync-us+
  +frontier-max-antidos-us+
  +frontier-max-perturb-bound+
  +frontier-cartridge-schema+
  +frontier-cartridge-iface+
  +frontier-cartridge-grammar+
  +frontier-godelian-sig+
  with-frontier-lock
  (struct-out frontier-governance-coord)
  frontier-governance-create
  frontier-governance-close!
  frontier-governance-closed?
  frontier-graph-epoch
  frontier-rewind-epoch
  frontier-godelian-epoch
  frontier-mcde-profile-epoch
  frontier-governance-epochs
  frontier-governance-all-engines-safe?
  %frontier-lookup-motif-slot
  %frontier-reserve-motif-slot
  %frontier-publish-motif-slot!)

(def +frontier-direct-motif-cap+  2048)
(def +frontier-total-motif-cap+   4096)
(def +frontier-max-cones-bitmask+ 58)
(def +frontier-max-vsync-us+      1500)
(def +frontier-max-antidos-us+    500)
(def +frontier-max-perturb-bound+ 1000000000)
(def +frontier-cartridge-schema+  1)
(def +frontier-cartridge-iface+   "frontier-governance-iface")
(def +frontier-cartridge-grammar+ "frontier-governance-grammar")
(def +frontier-godelian-sig+      7919)

(defrules with-frontier-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu
     body ...)))

(defstruct frontier-governance-coord
  ((mu                    : :t)
   (closed-b              : :t)       ;; atomic-fxbox: 0=open, 1=closed
   (n-cones               : :fixnum)
   ;; Atomic monotonic cross-pillar epoch registers (wait-free reads)
   (graph-epoch-b         : :t)
   (rewind-epoch-b        : :t)
   (godelian-epoch-b      : :t)
   (foreign-rev-epoch-b   : :t)
   (mcde-profile-epoch-b  : :t)
   ;; Governance ceilings and masks
   (host-cap-ceiling      : :fixnum)
   (root-tcb-mask         : :fixnum)
   (fast-oracle-mask-b    : :t)
   (crdt-verified-mask-b  : :t)
   ;; Active silicon synthesis triple-epoch fence state (under mu)
   (silicon-fence-open?   : :boolean)
   (cert-graph-epoch      : :fixnum)
   (cert-rewind-epoch     : :fixnum)
   (cert-godelian-epoch   : :fixnum)
   ;; Nine verified Still-Slab / Still-Bitset `Std.Algorithms` engines
   (gdm-engine            : graph-diff-morphism)
   (rec-engine            : reversible-slab)
   (cccr-engine           : cccr-store)
   (cartridge-engine      : skill-cartridge-bank)
   (mesh-engine           : byzantine-epistemic-mesh)
   (sev-engine            : sev-store)
   (esjs-engine           : esjs-store)
   (srt-engine            : srt-store)
   (mcde-engine           : mcde-store)
   ;; Lock-free atomic-fxbox open-addressed overflow table for motif-key outside [0, 2047]
   (unsat-overflow-keys   : :vector)
   (unsat-count-b         : :t)
   (cartridge-key-seq-b   : :t)
   (lineage-pool          : :t)
   ;; Lock-free telemetry counters
   (waves-committed       : :t)
   (waves-rejected        : :t)
   (cones-rewound         : :t)
   (motifs-refuted        : :t)
   (unsat-cache-blocks    : :t)
   (censorship-blocked    : :t)
   (cartridges-l0         : :t)
   (cartridges-prob       : :t)
   (cartridges-rej        : :t)
   (byzantine-merged      : :t)
   (byzantine-rejected    : :t)
   (antidos-dropped       : :t)
   (reward-hacks-blk      : :t)
   (depth-exits-cert      : :t)
   (depth-exit-blocks     : :t)
   (silicon-certified     : :t)
   (silicon-executed      : :t)
   (stale-silicon-blk     : :t)
   (residuals-admitted    : :t)
   (stale-residual-blk    : :t))
  final: #t)

(def (frontier-governance-create (n-cones : :fixnum := 64)
                                 (log-cap : :fixnum := 512)
                                 (host-cap-ceiling : :fixnum := #b0111)
                                 (root-tcb-mask : :fixnum := #b1111)
                                 (lineage-pool #f)) => frontier-governance-coord
  (let* ((safe-cones (fxmax 4 (fxmin +frontier-max-cones-bitmask+ n-cones)))
         (safe-log   (fxmax 16 log-cap))
         (safe-cap   (fxmax 0 host-cap-ceiling))
         (safe-root  (fxand (fxmax 0 root-tcb-mask) #xFFFFFFFF))
         (init-fast  (fxand 1 safe-root))
         (gdm        (graph-diff-morphism-create (fxmax 64 safe-cones)))
         (rec        (reversible-slab-create safe-cones safe-log))
         (cccr       (cccr-store-create +frontier-total-motif-cap+))
         (cbank      (skill-cartridge-bank-create
                       +frontier-cartridge-schema+
                       +frontier-cartridge-iface+
                       +frontier-cartridge-grammar+
                       safe-cap 64))
         (mesh       (byzantine-mesh-create "frontier-governance" safe-cap 1 128))
         (sev        (sev-store-create 64 1))
         (esjs       (esjs-store-create 64))
         (srt        (srt-store-create 64 64))
         (mcde       (mcde-store-create))
         (ovf-keys   (let ((v (make-vector +frontier-direct-motif-cap+ #f)))
                       (let lp ((i 0 :- :fixnum))
                         (when (fx< i +frontier-direct-motif-cap+)
                           (vector-set! v i (make-atomic-fxbox 0))
                           (lp (fx+ i 1))))
                       v)))
    (sev-seed-root-word! sev 0 safe-root)
    (when (fx= init-fast 1)
      (sev-seed-base-fast-state! sev 0))
    (make-frontier-governance-coord
      (make-completion-fifo-gate 'frontier-governance)
      (make-atomic-fxbox 0)
      safe-cones
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 1)
      safe-cap
      safe-root
      (make-atomic-fxbox init-fast)
      (make-atomic-fxbox 0)
      #f 0 0 0
      gdm rec cccr cbank mesh sev esjs srt mcde
      ovf-keys
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      lineage-pool
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (frontier-governance-closed? (coord : frontier-governance-coord)) => :boolean
  (fx= (atomic-fxbox-ref (frontier-governance-coord-closed-b coord) (memory-order acquire)) 1))

;; Exact-once atomic shutdown fence: closes silicon effect fence and freezes all mutations.
(def (frontier-governance-close! (coord : frontier-governance-coord)) => :boolean
  (if (fx= (atomic-fxbox-swap!
             (frontier-governance-coord-closed-b coord) 1 (memory-order acquire-release))
           0)
    (begin
      (with-frontier-lock (frontier-governance-coord-mu coord)
        (frontier-governance-coord-silicon-fence-open?-set! coord #f)
        (esjs-rewind-fence! (frontier-governance-coord-esjs-engine coord)))
      #t)
    #f))

;; Wait-free single-value atomic epoch accessors.
(def (frontier-graph-epoch (coord : frontier-governance-coord)) => :fixnum
  (atomic-fxbox-ref (frontier-governance-coord-graph-epoch-b coord) (memory-order acquire)))

(def (frontier-rewind-epoch (coord : frontier-governance-coord)) => :fixnum
  (atomic-fxbox-ref (frontier-governance-coord-rewind-epoch-b coord) (memory-order acquire)))

(def (frontier-godelian-epoch (coord : frontier-governance-coord)) => :fixnum
  (atomic-fxbox-ref (frontier-governance-coord-godelian-epoch-b coord) (memory-order acquire)))

(def (frontier-mcde-profile-epoch (coord : frontier-governance-coord)) => :fixnum
  (atomic-fxbox-ref (frontier-governance-coord-mcde-profile-epoch-b coord) (memory-order acquire)))

;; Wait-free snapshot of live cross-pillar epochs:
;; (values graph-epoch rewind-epoch godelian-epoch foreign-rev-epoch)
(def (frontier-governance-epochs (coord : frontier-governance-coord))
  (values
    (frontier-graph-epoch coord)
    (frontier-rewind-epoch coord)
    (frontier-godelian-epoch coord)
    (atomic-fxbox-ref (frontier-governance-coord-foreign-rev-epoch-b coord) (memory-order acquire))))

;; Live health audit verifying all nine Still-Slab / Still-Bitset engines + TCB subset invariant.
(def (frontier-governance-all-engines-safe? (coord : frontier-governance-coord)) => :boolean
  (let* ((fast (atomic-fxbox-ref (frontier-governance-coord-fast-oracle-mask-b coord) (memory-order acquire)))
         (root (frontier-governance-coord-root-tcb-mask coord)))
    (and (not (frontier-governance-closed? coord))
         (fx= (fxand fast root) fast)
         (graph-diff-safe? (frontier-governance-coord-gdm-engine coord))
         (reversible-slab-safe? (frontier-governance-coord-rec-engine coord))
         (cccr-safe? (frontier-governance-coord-cccr-engine coord))
         (skill-cartridge-bank-safe? (frontier-governance-coord-cartridge-engine coord))
         (byzantine-mesh-safe? (frontier-governance-coord-mesh-engine coord))
         (sev-safe? (frontier-governance-coord-sev-engine coord))
         (esjs-safe? (frontier-governance-coord-esjs-engine coord))
         (srt-safe? (frontier-governance-coord-srt-engine coord))
         (mcde-safe? (frontier-governance-coord-mcde-engine coord)))))

;; Overflow-safe motif slot lookup / two-phase atomic reserve+publish.
;; Keys in [0, 2047] direct-map 1-to-1; out-of-range keys probe atomic-fxbox
;; `unsat-overflow-keys` (sentinel `0` is impossible for out-of-range keys) and
;; map to slots [2048, 4095]. Uses `(fxand motif-key mask)` to avoid `fxabs`
;; overflow on `most-negative-fixnum`.
(def (%frontier-lookup-motif-slot (coord : frontier-governance-coord)
                                  (motif-key : :fixnum)
                                  (for-insert? : :boolean)) => :fixnum
  (if (and (fx>= motif-key 0) (fx< motif-key +frontier-direct-motif-cap+))
    motif-key
    (let* ((ovf  (frontier-governance-coord-unsat-overflow-keys coord))
           (mask (fx- +frontier-direct-motif-cap+ 1))
           (h0   (fxand motif-key mask)))
      (let lp ((step 0))
        (if (fx>= step +frontier-direct-motif-cap+)
          -1
          (let* ((idx (fxand (fx+ h0 step) mask))
                 (box (vector-ref ovf idx))
                 (cur (atomic-fxbox-ref box (memory-order acquire))))
            (cond
              ((fx= cur motif-key)
               (fx+ +frontier-direct-motif-cap+ idx))
              ((fx= cur 0)
               (if for-insert?
                 (if (atomic-fxbox-try-transition! box 0 motif-key)
                   (fx+ +frontier-direct-motif-cap+ idx)
                   (if (fx= (atomic-fxbox-ref box (memory-order acquire)) motif-key)
                     (fx+ +frontier-direct-motif-cap+ idx)
                     (lp (fx+ step 1))))
                 -1))
              (else (lp (fx+ step 1))))))))))

;; Reserve an existing or free slot under `coord.mu` WITHOUT publishing the key yet,
;; so `cccr-admit-peer-clause!` becomes visible BEFORE wait-free readers observe the key.
(def (%frontier-reserve-motif-slot (coord : frontier-governance-coord)
                                   (motif-key : :fixnum)) => :fixnum
  (if (and (fx>= motif-key 0) (fx< motif-key +frontier-direct-motif-cap+))
    motif-key
    (let* ((ovf  (frontier-governance-coord-unsat-overflow-keys coord))
           (mask (fx- +frontier-direct-motif-cap+ 1))
           (h0   (fxand motif-key mask)))
      (let lp ((step 0))
        (if (fx>= step +frontier-direct-motif-cap+)
          -1
          (let* ((idx (fxand (fx+ h0 step) mask))
                 (cur (atomic-fxbox-ref (vector-ref ovf idx) (memory-order acquire))))
            (if (or (fx= cur motif-key) (fx= cur 0))
              (fx+ +frontier-direct-motif-cap+ idx)
              (lp (fx+ step 1)))))))))

(def (%frontier-publish-motif-slot! (coord : frontier-governance-coord)
                                    (slot : :fixnum)
                                    (motif-key : :fixnum)) => :void
  (when (fx>= slot +frontier-direct-motif-cap+)
    (let* ((ovf (frontier-governance-coord-unsat-overflow-keys coord))
           (idx (fx- slot +frontier-direct-motif-cap+)))
      (atomic-fxbox-set! (vector-ref ovf idx) motif-key (memory-order release))))
  (void))

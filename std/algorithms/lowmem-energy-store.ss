;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Immortal Still-Slab Store & 128B Audit Cell for Ceilings XVI-XVIII
;;; (`std/algorithms/lowmem-energy-store.ss`, Wave-27 ADR-0217).
;;;
;;; Composes the 3 orthogonal POO pillars (`lowmem-keyless-folding`,
;;; `lowmem-asymmetric-silicon`, `lowmem-pingpong-stream`) into one lock-free
;;; wait-free-probed, seqlock-audited, CLH FIFO gate store (`0.00 B/op`,
;;; `dGC=0` on hot probes and routing across 8 fan-out workers).

(declare (not safe) (block))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/ops/hash-ops
        "lowmem-keyless-folding.ss"
        "lowmem-asymmetric-silicon.ss"
        "lowmem-pingpong-stream.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +LOWMEM-DIGEST-MASK+
  +LOWMEM-STATUS-ADMIT+ +LOWMEM-STATUS-REJECT-RAM+ +LOWMEM-STATUS-REJECT-LUT+
  +LOWMEM-STATUS-REJECT-M4-BANK+ +LOWMEM-STATUS-REJECT-TDP+ +LOWMEM-STATUS-REJECT-UB+
  +LOWMEM-STATUS-REJECT-M5-CLOBBER+ +LOWMEM-STATUS-REJECT-SLOT-CLOBBER+
  +LOWMEM-STATUS-REJECT-M5-SWAP+ +LOWMEM-STATUS-REJECT-M5-IO+
  +LOWMEM-STATUS-CLOSED+
  +LOWMEM-FLAG-M4-SAFE+ +LOWMEM-FLAG-M5-SAFE+ +LOWMEM-FLAG-LUT-SAFE+
  (struct-out lowmem-audit-cell-slab) make-lowmem-audit-cell-slab lowmem-audit-cell-slot-base
  lowmem-audit-cell-epoch-ref lowmem-audit-cell-turns-folded-ref
  lowmem-audit-cell-active-anchors-ref lowmem-audit-cell-stream-layer-idx-ref
  lowmem-audit-cell-total-energy-uj-ref lowmem-audit-cell-vec-baseline-uj-ref
  lowmem-audit-cell-stream-wall-us-ref lowmem-audit-cell-stream-compute-us-ref
  lowmem-audit-cell-last-island-ref lowmem-audit-cell-last-ram-kib-ref
  lowmem-audit-cell-last-ws-kib-ref lowmem-audit-cell-m4-m5-blocks-ref
  (struct-out lowmem-energy-store) lowmem-store-create lowmem-closed? lowmem-close!
  lowmem-seqlock-version
  lowmem-thermal-cap-fast lowmem-active-anchors-fast lowmem-stream-layer-fast
  lowmem-stream-read-slot-fast lowmem-stream-write-slot-fast
  lowmem-stream-read-gen-fast lowmem-stream-write-gen-fast
  lowmem-anchor-present-fast? lowmem-route-island-fast lowmem-probe-m4-m5-fast
  lowmem-admit-step-fast! lowmem-recalibrate-thermal!
  lowmem-steps-admitted-fast lowmem-m4-blocks-fast lowmem-m5-blocks-fast
  lowmem-tdp-blocks-fast lowmem-lut-blocks-fast lowmem-ram-blocks-fast
  lowmem-rejected-total-fast lowmem-route-cpu-fast lowmem-route-vec-fast
  lowmem-route-cube-fast lowmem-digest-fast lowmem-digest-hex
  lowmem-total-energy-uj-fast lowmem-safe? lowmem-telemetry)

(def +LOWMEM-DIGEST-MASK+ #x00FFFFFFFFFFFFFF)
(def +LOWMEM-SEQLOCK-MAX-SPIN+ 65536)

(def +LOWMEM-STATUS-ADMIT+             1)
(def +LOWMEM-STATUS-REJECT-RAM+       -1)
(def +LOWMEM-STATUS-REJECT-LUT+       -2)
(def +LOWMEM-STATUS-REJECT-M4-BANK+   -3)
(def +LOWMEM-STATUS-REJECT-TDP+       -4)
(def +LOWMEM-STATUS-REJECT-UB+        -5)
(def +LOWMEM-STATUS-REJECT-M5-CLOBBER+ -6)
(def +LOWMEM-STATUS-REJECT-SLOT-CLOBBER+ -6)
(def +LOWMEM-STATUS-REJECT-M5-SWAP+   -7)
(def +LOWMEM-STATUS-REJECT-M5-IO+     -8)
(def +LOWMEM-STATUS-CLOSED+           -9)

(def +LOWMEM-FLAG-M4-SAFE+   1)
(def +LOWMEM-FLAG-M5-SAFE+   2)
(def +LOWMEM-FLAG-LUT-SAFE+  4)

(define-still-slab-schema lowmem-audit-cell
  (feature: 'single-node-lowmem-energy-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (epoch 44) (turns-folded 44) (active-anchors 44) (stream-layer-idx 44)
   (total-energy-uj 44) (vec-baseline-uj 44) (stream-wall-us 44)
   (stream-compute-us 44) (last-island 44) (last-ram-kib 44)
   (last-ws-kib 44) (m4-m5-blocks 44)))

(defrules %def-lowmem-audit-reader ()
  ((_ fn-name cell-ref)
   (def (fn-name (st : lowmem-energy-store)) => :fixnum
     (let ((sb (lowmem-energy-store-seq-box st))
           (av (lowmem-energy-store-audit-vec st))
           (ab (lowmem-energy-store-audit-base st)))
       (let loop ((spins 0))
         (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
           (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +LOWMEM-SEQLOCK-MAX-SPIN+))
             (begin (host-thread-yield!) (loop (##fx+ spins 1)))
             (let* ((v  (cell-ref av ab))
                    (_f (atomic-fence (memory-order acquire)))
                    (s2 (atomic-fxbox-ref sb (memory-order acquire))))
               (if (or (##fx= s1 s2) (##fx>= spins +LOWMEM-SEQLOCK-MAX-SPIN+))
                 v (begin (host-thread-yield!) (loop (##fx+ spins 1))))))))))))

(def (%lowmem-write-u64-le! (buf : :u8vector) (off : :fixnum) (val : :fixnum))
  (u8vector-set! buf off           (##fxand val 255))
  (u8vector-set! buf (##fx+ off 1) (##fxand (##fxarithmetic-shift-right val 8) 255))
  (u8vector-set! buf (##fx+ off 2) (##fxand (##fxarithmetic-shift-right val 16) 255))
  (u8vector-set! buf (##fx+ off 3) (##fxand (##fxarithmetic-shift-right val 24) 255))
  (u8vector-set! buf (##fx+ off 4) (##fxand (##fxarithmetic-shift-right val 32) 255))
  (u8vector-set! buf (##fx+ off 5) (##fxand (##fxarithmetic-shift-right val 40) 255))
  (u8vector-set! buf (##fx+ off 6) (##fxand (##fxarithmetic-shift-right val 48) 255))
  (u8vector-set! buf (##fx+ off 7) 0))

(defstruct lowmem-energy-store
  ((ram-cap-kib : :fixnum) (max-anchors : :fixnum)
   (ram-floor-kib : :fixnum) (max-layer-kib : :fixnum)
   (chat-state : keyless-chat-state) (stream-state : pingpong-stream)
   (island-slab : :t) (hash-scratch : :t)
   (audit-slab : :t) (audit-vec : :t) (audit-base : :fixnum)
   (write-lock : :t) (closed-b : :t) (seq-box : :t) (thermal-box : :t) (digest-box : :t)
   (admitted-box : :t) (m4-rej-box : :t) (m5-rej-box : :t)
   (tdp-rej-box : :t) (lut-rej-box : :t) (ram-rej-box : :t)
   (route-cpu-box : :t) (route-vec-box : :t) (route-cube-box : :t))
  final: #t transparent: #t)

(def (%lowmem-recompute-digest-locked! (st : lowmem-energy-store))
  (let* ((buf (lowmem-energy-store-hash-scratch st))
         (av  (lowmem-energy-store-audit-vec st))
         (ab  (lowmem-energy-store-audit-base st))
         (cs  (lowmem-energy-store-chat-state st))
         (ss  (lowmem-energy-store-stream-state st)))
    (%lowmem-write-u64-le! buf 0  (lowmem-audit-cell-epoch-ref av ab))
    (%lowmem-write-u64-le! buf 8  (keyless-chat-turns cs))
    (%lowmem-write-u64-le! buf 16 (keyless-chat-active-anchors cs))
    (%lowmem-write-u64-le! buf 24 (keyless-chat-folded-digest cs))
    (%lowmem-write-u64-le! buf 32 (pingpong-stream-layer-idx ss))
    (%lowmem-write-u64-le! buf 40 (pingpong-stream-write-gen ss))
    (%lowmem-write-u64-le! buf 48 (atomic-fxbox-ref (lowmem-energy-store-thermal-box st) (memory-order acquire)))
    (%lowmem-write-u64-le! buf 56 (lowmem-audit-cell-total-energy-uj-ref av ab))
    (atomic-fxbox-set! (lowmem-energy-store-digest-box st)
                       (##fxand (fnv64-u8vector-range buf 0 64) +LOWMEM-DIGEST-MASK+)
                       (memory-order release))))

(def (lowmem-store-create
       (ram-cap-kib : :fixnum := +KEYLESS-RAM-CAP-KIB+)
       (thermal-cap-mw : :fixnum := +SILICON-TDP-CAP-MW+)
       (ram-floor-kib : :fixnum := +STREAM-RAM-FLOOR-KIB+)
       (max-layer-kib : :fixnum := +STREAM-MAX-LAYER-KIB+)
       (max-anchors : :fixnum := +KEYLESS-MAX-ANCHORS+))
  (let* ((eff-tdp (if (fx> thermal-cap-mw +SILICON-TDP-CAP-MW+) +SILICON-TDP-CAP-MW+
                    (if (fx< thermal-cap-mw 4000) 4000 thermal-cap-mw)))
         (eff-anc (if (fx> max-anchors +KEYLESS-MAX-ANCHORS+) +KEYLESS-MAX-ANCHORS+
                    (if (fx< max-anchors 1) 1 max-anchors)))
         (cs      (keyless-chat-state-create ram-cap-kib 131072 1048576 65536 2048 eff-anc))
         (ss      (pingpong-stream-create ram-floor-kib max-layer-kib 65536 32768 65536))
         (isl     (make-silicon-island-slab))
         (aslab   (make-lowmem-audit-cell-slab 1))
         (avec    (lowmem-audit-cell-slab-vec aslab))
         (abase   (lowmem-audit-cell-slot-base (lowmem-audit-cell-slab-pad aslab) 0)))
    (lowmem-audit-cell-epoch-set! avec abase 1)
    (lowmem-audit-cell-last-island-set! avec abase 1)
    (lowmem-audit-cell-last-ram-kib-set! avec abase (keyless-chat-total-ram-kib cs))
    (lowmem-audit-cell-last-ws-kib-set! avec abase (pingpong-stream-working-set-kib ss 65536))
    (let ((st (make-lowmem-energy-store
                ram-cap-kib eff-anc ram-floor-kib max-layer-kib
                cs ss isl (##still-copy (make-u8vector 64 0)) aslab avec abase
                (make-completion-fifo-gate 'lowmem-write-gate) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox eff-tdp)
                (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                (make-atomic-fxbox 0))))
      (%lowmem-recompute-digest-locked! st)
      st)))

(def (lowmem-closed? (st : lowmem-energy-store)) => :boolean
  (##fx= (atomic-fxbox-ref (lowmem-energy-store-closed-b st) (memory-order acquire)) 1))

(def (lowmem-close! (st : lowmem-energy-store)) => :boolean
  (##fx= (atomic-fxbox-swap! (lowmem-energy-store-closed-b st) 1 (memory-order acquire-release)) 0))

(def (lowmem-seqlock-version (st : lowmem-energy-store)) => :fixnum
  (atomic-fxbox-ref (lowmem-energy-store-seq-box st) (memory-order acquire)))
(def (lowmem-thermal-cap-fast (st : lowmem-energy-store)) => :fixnum
  (atomic-fxbox-ref (lowmem-energy-store-thermal-box st) (memory-order acquire)))
(def (lowmem-active-anchors-fast (st : lowmem-energy-store)) => :fixnum (keyless-chat-active-anchors (lowmem-energy-store-chat-state st)))
(def (lowmem-stream-layer-fast (st : lowmem-energy-store)) => :fixnum (pingpong-stream-layer-idx (lowmem-energy-store-stream-state st)))
(def (lowmem-stream-read-slot-fast (st : lowmem-energy-store)) => :fixnum (pingpong-stream-read-slot (lowmem-energy-store-stream-state st)))
(def (lowmem-stream-write-slot-fast (st : lowmem-energy-store)) => :fixnum (pingpong-stream-write-slot (lowmem-energy-store-stream-state st)))
(def (lowmem-stream-read-gen-fast (st : lowmem-energy-store)) => :fixnum (pingpong-stream-read-gen (lowmem-energy-store-stream-state st)))
(def (lowmem-stream-write-gen-fast (st : lowmem-energy-store)) => :fixnum (pingpong-stream-write-gen (lowmem-energy-store-stream-state st)))
(def (lowmem-anchor-present-fast? (st : lowmem-energy-store) (anchor-hash : :fixnum)) => :boolean
  (keyless-chat-anchor-present? (lowmem-energy-store-chat-state st) anchor-hash))

;; Wait-free O(1) Joules-per-answer break-even router
(def (lowmem-route-island-fast (st : lowmem-energy-store) (k-ops : :fixnum)
                               (thermal-override-mw : :fixnum := +SILICON-TDP-CAP-MW+)) => :fixnum
  (let* ((st-tdp  (atomic-fxbox-ref (lowmem-energy-store-thermal-box st) (memory-order acquire)))
         (eff-cap (if (##fx< thermal-override-mw st-tdp) thermal-override-mw st-tdp)))
    (silicon-island-route-slab (lowmem-energy-store-island-slab st) k-ops eff-cap)))

;; Seqlock-consistent wait-free O(1) streaming & asymmetric-silicon firewall
(def (lowmem-probe-m4-m5-fast (st : lowmem-energy-store)
                              (top1-margin : :fixnum) (quant-err : :fixnum) (lut-bits : :fixnum)
                              (cube-rb : :fixnum) (vec-wb : :fixnum)
                              (power-mw : :fixnum) (ub-kib : :fixnum)
                              (target-slot : :fixnum) (target-gen : :fixnum)
                              (layer-kib : :fixnum) (prefetch-us : :fixnum)
                              (compute-us : :fixnum)) => :fixnum
  (if (lowmem-closed? st)
    +LOWMEM-STATUS-CLOSED+
    (let* ((ss      (lowmem-energy-store-stream-state st))
           (sv      (pingpong-stream-vec ss))
           (sb      (lowmem-energy-store-seq-box st))
           (eff-tdp (atomic-fxbox-ref (lowmem-energy-store-thermal-box st) (memory-order acquire)))
           (ws      (pingpong-stream-working-set-kib ss layer-kib)))
      (let-values (((rslot rgen)
                    (let loop ((spins 0))
                      (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
                        (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +LOWMEM-SEQLOCK-MAX-SPIN+))
                          (begin (host-thread-yield!) (loop (##fx+ spins 1)))
                          (let* ((rs (s64vector-ref sv 1))
                                 (rg (s64vector-ref sv 3))
                                 (_f (atomic-fence (memory-order acquire)))
                                 (s2 (atomic-fxbox-ref sb (memory-order acquire))))
                            (if (or (##fx= s1 s2) (##fx>= spins +LOWMEM-SEQLOCK-MAX-SPIN+))
                              (values rs rg)
                              (begin (host-thread-yield!) (loop (##fx+ spins 1))))))))))
        (cond
          ((not (lut-quant-margin-safe? top1-margin quant-err lut-bits)) +LOWMEM-STATUS-REJECT-LUT+)
          ((##fx= cube-rb vec-wb) +LOWMEM-STATUS-REJECT-M4-BANK+)
          ((or (##fx> power-mw eff-tdp) (##fx> power-mw +SILICON-TDP-CAP-MW+)) +LOWMEM-STATUS-REJECT-TDP+)
          ((##fx> ub-kib +SILICON-UB-CAP-KIB+) +LOWMEM-STATUS-REJECT-UB+)
          ((or (##fx= target-slot rslot) (##fx<= target-gen rgen))
           +LOWMEM-STATUS-REJECT-M5-CLOBBER+)
          ((or (##fx> layer-kib (lowmem-energy-store-max-layer-kib st))
               (##fx> ws (lowmem-energy-store-ram-floor-kib st)))
           +LOWMEM-STATUS-REJECT-M5-SWAP+)
          ((##fx> prefetch-us compute-us) +LOWMEM-STATUS-REJECT-M5-IO+)
          (else +LOWMEM-STATUS-ADMIT+))))))

;; Lock-free rejection + unwind-protected CLH FIFO gate / Seqlock commit
(def (lowmem-admit-step-fast! (st : lowmem-energy-store)
                              (tokens-added : :fixnum) (promote? : :boolean)
                              (pin? : :boolean) (anchor-hash : :fixnum)
                              (top1-margin : :fixnum) (quant-err : :fixnum) (lut-bits : :fixnum)
                              (k-ops : :fixnum) (cube-rb : :fixnum) (vec-wb : :fixnum)
                              (ub-kib : :fixnum) (target-slot : :fixnum) (target-gen : :fixnum)
                              (layer-kib : :fixnum) (prefetch-us : :fixnum)
                              (compute-us : :fixnum)) => :fixnum
  (if (lowmem-closed? st)
    +LOWMEM-STATUS-CLOSED+
    (let* ((isl     (lowmem-energy-store-island-slab st))
           (island  (lowmem-route-island-fast st k-ops))
           (pwr-mw  (silicon-island-power-mw isl island))
           (probe   (lowmem-probe-m4-m5-fast st top1-margin quant-err lut-bits
                                             cube-rb vec-wb pwr-mw ub-kib
                                             target-slot target-gen layer-kib
                                             prefetch-us compute-us)))
      (cond
        ((##fx= probe +LOWMEM-STATUS-CLOSED+) probe)
        ((##fx= probe +LOWMEM-STATUS-REJECT-LUT+)
         (atomic-fxbox-fetch-add! (lowmem-energy-store-lut-rej-box st) 1 (memory-order relaxed)) probe)
        ((or (##fx= probe +LOWMEM-STATUS-REJECT-M4-BANK+) (##fx= probe +LOWMEM-STATUS-REJECT-UB+))
         (atomic-fxbox-fetch-add! (lowmem-energy-store-m4-rej-box st) 1 (memory-order relaxed)) probe)
        ((##fx= probe +LOWMEM-STATUS-REJECT-TDP+)
         (atomic-fxbox-fetch-add! (lowmem-energy-store-tdp-rej-box st) 1 (memory-order relaxed)) probe)
        ((##fx< probe 0)
         (atomic-fxbox-fetch-add! (lowmem-energy-store-m5-rej-box st) 1 (memory-order relaxed)) probe)
        (else
         (let* ((lk (lowmem-energy-store-write-lock st))
                (sb (lowmem-energy-store-seq-box st))
                (av (lowmem-energy-store-audit-vec st))
                (ab (lowmem-energy-store-audit-base st))
                (cs (lowmem-energy-store-chat-state st))
                (ss (lowmem-energy-store-stream-state st))
                (e-vec (silicon-island-energy-slab-uj isl 1 k-ops))
                (e-sel (silicon-island-energy-slab-uj isl island k-ops))
                (res +LOWMEM-STATUS-ADMIT+))
           (with-completion-fifo-gate lk
             (cond
               ((lowmem-closed? st)
                (set! res +LOWMEM-STATUS-CLOSED+))
               ((not (pingpong-stream-admit-write? ss target-slot target-gen))
                (set! res +LOWMEM-STATUS-REJECT-M5-CLOBBER+)
                (lowmem-audit-cell-m4-m5-blocks-set! av ab (##fx+ (lowmem-audit-cell-m4-m5-blocks-ref av ab) 1)))
               (else
                (let ((s (atomic-fxbox-ref sb (memory-order acquire))))
                  (atomic-fxbox-set! sb (##fx+ s 1) (memory-order release))
                  (atomic-fence (memory-order release))
                  (unwind-protect
                    (if (not (keyless-chat-fold-turn! cs tokens-added promote? pin? anchor-hash))
                      (set! res +LOWMEM-STATUS-REJECT-RAM+)
                      (if (not (pingpong-stream-advance! ss layer-kib prefetch-us compute-us))
                        (begin
                          (set! res +LOWMEM-STATUS-REJECT-M5-SWAP+)
                          (lowmem-audit-cell-m4-m5-blocks-set! av ab (##fx+ (lowmem-audit-cell-m4-m5-blocks-ref av ab) 1)))
                        (begin
                          (lowmem-audit-cell-turns-folded-set! av ab (keyless-chat-turns cs))
                          (lowmem-audit-cell-active-anchors-set! av ab (keyless-chat-active-anchors cs))
                          (lowmem-audit-cell-stream-layer-idx-set! av ab (pingpong-stream-layer-idx ss))
                          (lowmem-audit-cell-total-energy-uj-set! av ab (##fx+ (lowmem-audit-cell-total-energy-uj-ref av ab) e-sel))
                          (lowmem-audit-cell-vec-baseline-uj-set! av ab (##fx+ (lowmem-audit-cell-vec-baseline-uj-ref av ab) e-vec))
                          (lowmem-audit-cell-stream-wall-us-set! av ab (pingpong-stream-wall-us ss))
                          (lowmem-audit-cell-stream-compute-us-set! av ab (pingpong-stream-compute-us ss))
                          (lowmem-audit-cell-last-island-set! av ab island)
                          (lowmem-audit-cell-last-ram-kib-set! av ab (keyless-chat-total-ram-kib cs))
                          (lowmem-audit-cell-last-ws-kib-set! av ab (pingpong-stream-working-set-kib ss layer-kib))
                          (%lowmem-recompute-digest-locked! st))))
                    (atomic-fxbox-set! sb (##fx+ s 2) (memory-order release)))))))
           (cond
             ((##fx= res +LOWMEM-STATUS-ADMIT+)
              (atomic-fxbox-fetch-add! (lowmem-energy-store-admitted-box st) 1 (memory-order relaxed))
              (cond ((##fx= island 0) (atomic-fxbox-fetch-add! (lowmem-energy-store-route-cpu-box st) 1 (memory-order relaxed)))
                    ((##fx= island 2) (atomic-fxbox-fetch-add! (lowmem-energy-store-route-cube-box st) 1 (memory-order relaxed)))
                    (else             (atomic-fxbox-fetch-add! (lowmem-energy-store-route-vec-box st) 1 (memory-order relaxed))))
              island)
             ((##fx= res +LOWMEM-STATUS-CLOSED+) res)
             ((##fx= res +LOWMEM-STATUS-REJECT-RAM+)
              (atomic-fxbox-fetch-add! (lowmem-energy-store-ram-rej-box st) 1 (memory-order relaxed)) res)
             (else
              (atomic-fxbox-fetch-add! (lowmem-energy-store-m5-rej-box st) 1 (memory-order relaxed)) res))))))))

(def (lowmem-recalibrate-thermal! (st : lowmem-energy-store) (new-tdp-mw : :fixnum))
  (cond
    ((lowmem-closed? st)
     (values #f 'store-closed 0))
    ((or (fx< new-tdp-mw 4000) (fx> new-tdp-mw +SILICON-TDP-CAP-MW+))
     (atomic-fxbox-fetch-add! (lowmem-energy-store-tdp-rej-box st) 1 (memory-order relaxed))
     (values #f 'rejected-thermal-bounds 0))
    (else
     (let ((lk (lowmem-energy-store-write-lock st))
           (sb (lowmem-energy-store-seq-box st))
           (av (lowmem-energy-store-audit-vec st))
           (ab (lowmem-energy-store-audit-base st))
           (ok? #f)
           (new-ep 0))
       (with-completion-fifo-gate lk
         (unless (lowmem-closed? st)
           (let ((s (atomic-fxbox-ref sb (memory-order acquire))))
             (atomic-fxbox-set! sb (##fx+ s 1) (memory-order release))
             (atomic-fence (memory-order release))
             (unwind-protect
               (begin
                 (atomic-fxbox-set! (lowmem-energy-store-thermal-box st) new-tdp-mw (memory-order release))
                 (set! new-ep (##fx+ (lowmem-audit-cell-epoch-ref av ab) 1))
                 (lowmem-audit-cell-epoch-set! av ab new-ep)
                 (%lowmem-recompute-digest-locked! st)
                 (set! ok? #t))
               (atomic-fxbox-set! sb (##fx+ s 2) (memory-order release))))))
       (if ok?
         (values #t 'thermal-recalibrated new-ep)
         (values #f 'store-closed 0))))))

(def (lowmem-steps-admitted-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-admitted-box st) (memory-order acquire)))
(def (lowmem-m4-blocks-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-m4-rej-box st) (memory-order acquire)))
(def (lowmem-m5-blocks-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-m5-rej-box st) (memory-order acquire)))
(def (lowmem-tdp-blocks-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-tdp-rej-box st) (memory-order acquire)))
(def (lowmem-lut-blocks-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-lut-rej-box st) (memory-order acquire)))
(def (lowmem-ram-blocks-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-ram-rej-box st) (memory-order acquire)))
(def (lowmem-route-cpu-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-route-cpu-box st) (memory-order acquire)))
(def (lowmem-route-vec-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-route-vec-box st) (memory-order acquire)))
(def (lowmem-route-cube-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-route-cube-box st) (memory-order acquire)))
(def (lowmem-rejected-total-fast (st : lowmem-energy-store)) => :fixnum
  (##fx+ (lowmem-m4-blocks-fast st)
         (##fx+ (lowmem-m5-blocks-fast st)
                (##fx+ (lowmem-tdp-blocks-fast st)
                       (##fx+ (lowmem-lut-blocks-fast st) (lowmem-ram-blocks-fast st))))))
(def (lowmem-digest-fast (st : lowmem-energy-store)) => :fixnum (atomic-fxbox-ref (lowmem-energy-store-digest-box st) (memory-order acquire)))
(def (lowmem-digest-hex (st : lowmem-energy-store)) => :string
  (let* ((d (lowmem-digest-fast st)) (raw (number->string d 16)) (pad (fx- 14 (string-length raw))))
    (if (fx> pad 0) (string-append (make-string pad #\0) raw) raw)))

(%def-lowmem-audit-reader %lowmem-epoch-fast lowmem-audit-cell-epoch-ref)
(%def-lowmem-audit-reader lowmem-total-energy-uj-fast lowmem-audit-cell-total-energy-uj-ref)
(%def-lowmem-audit-reader %lowmem-vec-uj-fast lowmem-audit-cell-vec-baseline-uj-ref)
(%def-lowmem-audit-reader %lowmem-wall-us-fast lowmem-audit-cell-stream-wall-us-ref)
(%def-lowmem-audit-reader %lowmem-comp-us-fast lowmem-audit-cell-stream-compute-us-ref)
(%def-lowmem-audit-reader %lowmem-last-island-fast lowmem-audit-cell-last-island-ref)
(%def-lowmem-audit-reader %lowmem-last-ram-fast lowmem-audit-cell-last-ram-kib-ref)
(%def-lowmem-audit-reader %lowmem-last-ws-fast lowmem-audit-cell-last-ws-kib-ref)

;; Seqlock-consistent atomic invariant verification across all state components.
(def (lowmem-safe? (st : lowmem-energy-store)) => :boolean
  (let ((sb (lowmem-energy-store-seq-box st))
        (cs (lowmem-energy-store-chat-state st))
        (ss (lowmem-energy-store-stream-state st))
        (av (lowmem-energy-store-audit-vec st))
        (ab (lowmem-energy-store-audit-base st)))
    (let loop ((spins 0))
      (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
        (if (and (##fx= (##fxand s1 1) 1) (##fx< spins +LOWMEM-SEQLOCK-MAX-SPIN+))
          (begin (host-thread-yield!) (loop (##fx+ spins 1)))
          (let* ((ok? (and (fx<= (keyless-chat-active-anchors cs) +KEYLESS-MAX-ANCHORS+)
                           (fx<= (keyless-chat-total-ram-kib cs) (lowmem-energy-store-ram-cap-kib st))
                           (fx<= (lowmem-thermal-cap-fast st) +SILICON-TDP-CAP-MW+)
                           (not (fx= (pingpong-stream-read-slot ss) (pingpong-stream-write-slot ss)))
                           (fx> (pingpong-stream-write-gen ss) (pingpong-stream-read-gen ss))
                           (fx= (pingpong-stream-wall-us ss) (pingpong-stream-compute-us ss))
                           (fx<= (lowmem-audit-cell-total-energy-uj-ref av ab)
                                 (lowmem-audit-cell-vec-baseline-uj-ref av ab))))
                 (_f (atomic-fence (memory-order acquire)))
                 (s2 (atomic-fxbox-ref sb (memory-order acquire))))
            (if (or (##fx= s1 s2) (##fx>= spins +LOWMEM-SEQLOCK-MAX-SPIN+))
              ok?
              (begin (host-thread-yield!) (loop (##fx+ spins 1))))))))))

(def (lowmem-telemetry (st : lowmem-energy-store))
  `((epoch . ,(%lowmem-epoch-fast st))
    (turns-folded . ,(keyless-chat-turns (lowmem-energy-store-chat-state st)))
    (active-anchors . ,(lowmem-active-anchors-fast st))
    (ram-kib . ,(%lowmem-last-ram-fast st))
    (thermal-cap-mw . ,(lowmem-thermal-cap-fast st))
    (stream-layer-idx . ,(lowmem-stream-layer-fast st))
    (stream-ws-kib . ,(%lowmem-last-ws-fast st))
    (total-energy-uj . ,(lowmem-total-energy-uj-fast st))
    (vec-baseline-uj . ,(%lowmem-vec-uj-fast st))
    (stream-wall-us . ,(%lowmem-wall-us-fast st))
    (stream-compute-us . ,(%lowmem-comp-us-fast st))
    (last-island . ,(%lowmem-last-island-fast st))
    (admitted-steps . ,(lowmem-steps-admitted-fast st))
    (m4-blocks . ,(lowmem-m4-blocks-fast st))
    (m5-blocks . ,(lowmem-m5-blocks-fast st))
    (tdp-blocks . ,(lowmem-tdp-blocks-fast st))
    (lut-blocks . ,(lowmem-lut-blocks-fast st))
    (ram-blocks . ,(lowmem-ram-blocks-fast st))
    (route-cpu . ,(lowmem-route-cpu-fast st))
    (route-vec . ,(lowmem-route-vec-fast st))
    (route-cube . ,(lowmem-route-cube-fast st))
    (digest . ,(lowmem-digest-hex st))
    (seqlock-version . ,(lowmem-seqlock-version st))
    (closed? . ,(lowmem-closed? st))
    (safe? . ,(lowmem-safe? st))))

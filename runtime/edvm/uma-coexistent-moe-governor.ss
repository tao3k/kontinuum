;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Stateful OS-Coexistent Elastic Precision MoE Governor (`OCM-1..4`, < 400 LOC,
;;; composing `./uma-coexistent-moe-policy.ss` and `HostOsProbePortCap.`).

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-memory-telemetry? host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-compressor-mib host-memory-telemetry-swapout-pages-per-s
                 host-memory-telemetry-decompress-pages-per-s
                 host-memory-telemetry-avail-burn-mib-per-s
                 host-memory-telemetry-kernel-pressure-level)
        "./intent-moe-residency.ss"
        "./uma-coexistent-moe-policy.ss")

(export
  (import: "./uma-coexistent-moe-policy.ss")
  (struct-out uma-coexist-governor)
  create-uma-coexistent-moe-governor
  uma-coexist-attach-bank!
  uma-coexist-stream-cold-direct!
  uma-coexist-sync-telemetry!
  uma-coexist-governor-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct uma-coexist-governor
  ((proto : :t) (fg-reserve-override : :fixnum) (cushion-mib : :fixnum)
   (decompress-warn-ps : :fixnum) (decompress-crit-ps : :fixnum)
   (compressor-warn-mib : :fixnum) (ring-cap-bytes : :fixnum)
   (direct-no-cache? : :boolean) (nominal-horizon : :fixnum)
   (current-regime : :symbol) (last-fg-floor-mib : :fixnum) (last-target-mib : :fixnum)
   (last-target-bytes : :integer)
   (active-ring-bytes : :fixnum) (file-backed-delta : :integer) (total-streamed-bytes : :integer)
   (sync-calls : :fixnum) (proactive-yields : :fixnum) (pressure-contracts : :fixnum)
   (critical-survivals : :fixnum) (inplace-demotions : :fixnum)
   (pressure-unloads : :fixnum) (deferred-demotions : :fixnum) (bytes-reclaimed : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#uma-coexist-governor)

(def (create-uma-coexistent-moe-governor
       fg-reserve-mib: (fg-ovr 0) cushion-mib: (cush #f)
       decompress-warn-ps: (dwarn #f) decompress-crit-ps: (dcrit #f)
       compressor-warn-mib: (cwarn #f) ring-cap-bytes: (rcap #f)
       direct-no-cache?: (nocache #t) nominal-horizon: (nhor #f)
       proto: (proto OsCoexistentElasticMoeProto.))
  => uma-coexist-governor
  (make-uma-coexist-governor
    proto (fxmax 0 fg-ovr)
    (or cush  (:- (.@ proto default-cushion-mib) :fixnum))
    (or dwarn (:- (.@ proto decompress-warn-ps) :fixnum))
    (or dcrit (:- (.@ proto decompress-crit-ps) :fixnum))
    (or cwarn (:- (.@ proto compressor-warn-mib) :fixnum))
    (or rcap  (:- (.@ proto direct-io-ring-cap-bytes) :fixnum))
    nocache
    (or nhor  (:- (.@ proto nominal-lookahead-horizon) :fixnum))
    'nominal 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

(def (uma-coexist-stream-cold-direct! (gov : uma-coexist-governor) (chunk-bytes : :fixnum)) => :fixnum
  (using (g gov :- uma-coexist-governor)
    (let* ((cb  (fxmax 0 chunk-bytes)) (act (fxmin g.ring-cap-bytes cb)))
      (set! g.active-ring-bytes act)
      (set! g.total-streamed-bytes (+ g.total-streamed-bytes cb))
      (unless g.direct-no-cache? (set! g.file-backed-delta (+ g.file-backed-delta cb)))
      (ocm-record-telemetry! 7 1)
      act)))

(def (%contract-bank-to-budget! (gov : uma-coexist-governor) (bank : intent-moe-bank)
                                (target-bytes : :integer) (max-prio : :fixnum)
                                (allow-cold-evict? : :boolean)) => :integer
  (using (g gov :- uma-coexist-governor)
    (using (b bank :- intent-moe-bank)
      (let ((cur (uma-coexist-bank-resident-bytes bank)) (reclaimed 0)
            (stage-tiers (if allow-cold-evict? '(hot-resident q2-eora q2-warm) '(hot-resident q2-eora))))
        (let plp ((prio 0))
          (when (and (fx<= prio max-prio) (> cur target-bytes))
            (for-each
              (lambda (src-tier)
                (when (> cur target-bytes)
                  (let llp ((l 0))
                    (when (and (fx< l b.n-layers) (> cur target-bytes))
                      (let ((svec (vector-ref b.layers l)))
                        (let elp ((e b.base-core-cap))
                          (when (and (fx< e b.n-experts) (> cur target-bytes))
                            (let ((s (vector-ref svec e)))
                              (when (and (eq? (intent-moe-slot-tier s) src-tier)
                                         (fx= (uma-coexist-contraction-priority
                                                b.base-core-cap b.active-intent-id b.active-clause-id s) prio))
                                (if (fx> (intent-moe-slot-inflight-pins s) 0)
                                  (begin
                                    (set! (intent-moe-slot-deferred-demote? s) #t)
                                    (set! g.deferred-demotions (fx+ g.deferred-demotions 1))
                                    (ocm-record-telemetry! 6 1))
                                  (let ((freed (intent-moe-slot-demote-step! bank s)))
                                    (when (fx> freed 0)
                                      (set! cur (- cur freed))
                                      (set! reclaimed (+ reclaimed freed))
                                      (if (eq? src-tier 'q2-warm)
                                        (begin (set! g.pressure-unloads (fx+ g.pressure-unloads 1))
                                               (ocm-record-telemetry! 5 1))
                                        (begin (set! g.inplace-demotions (fx+ g.inplace-demotions 1))
                                               (ocm-record-telemetry! 4 1))))))))
                            (elp (fx+ e 1)))))
                      (llp (fx+ l 1))))))
              stage-tiers)
            (plp (fx+ prio 1))))
        (when (> reclaimed 0)
          (set! g.bytes-reclaimed (+ g.bytes-reclaimed reclaimed))
          (ocm-record-telemetry! 8 (:- (quotient reclaimed 1024) :fixnum)))
        reclaimed))))

(def (uma-coexist-sync-telemetry! (gov : uma-coexist-governor) (bank : intent-moe-bank)
                                  telemetry: (tel-opt #f) target-bytes-override: (target-ovr #f))
  (using (g gov :- uma-coexist-governor)
    (using (b bank :- intent-moe-bank)
      (let* ((tel      (if (host-memory-telemetry? tel-opt) tel-opt (host-os-detailed-memory-telemetry)))
             (tram     (host-memory-telemetry-total-ram-mib tel))
             (avail    (host-memory-telemetry-effective-avail-mib tel))
             (comp     (host-memory-telemetry-compressor-mib tel))
             (swps     (host-memory-telemetry-swapout-pages-per-s tel))
             (dcps     (host-memory-telemetry-decompress-pages-per-s tel))
             (burn     (host-memory-telemetry-avail-burn-mib-per-s tel))
             (prs      (host-memory-telemetry-kernel-pressure-level tel))
             (fg-fl    (if (fx> g.fg-reserve-override 0)
                         g.fg-reserve-override
                         (uma-coexist-foreground-floor-mib tram proto: g.proto)))
             (regime   (uma-coexist-classify-regime
                         avail comp swps dcps burn prs fg-fl
                         cushion-mib: g.cushion-mib decompress-warn-ps: g.decompress-warn-ps
                         decompress-crit-ps: g.decompress-crit-ps compressor-warn-mib: g.compressor-warn-mib))
             (cur-b    (uma-coexist-bank-resident-bytes bank))
             (base-b   (* b.n-layers b.base-core-cap b.expert-bytes))
             (max-b    (* b.n-layers b.cap-per-layer b.expert-bytes))
             (cur-m    (:- (quotient (+ cur-b 1048575) 1048576) :fixnum))
             (base-m   (:- (quotient (+ base-b 1048575) 1048576) :fixnum))
             (max-m    (:- (quotient (+ max-b 1048575) 1048576) :fixnum))
             (prev-reg g.current-regime)
             (tgt-m    (uma-coexist-target-budget-mib base-m cur-m max-m fg-fl avail regime))
             (tgt-b    (cond
                         ((and (integer? target-ovr) (>= target-ovr base-b)) target-ovr)
                         ((eq? regime 'coexist-trim)
                          (if (and (eq? prev-reg 'coexist-trim) (> g.last-target-bytes 0))
                            (max base-b (min (* tgt-m 1048576) g.last-target-bytes))
                            (max base-b (min (* tgt-m 1048576) (quotient (* cur-b 3) 4)))))
                         ((eq? regime 'pressure-contract)
                          (if (and (eq? prev-reg 'pressure-contract) (> g.last-target-bytes 0))
                            (max base-b (min (* tgt-m 1048576) g.last-target-bytes))
                            (max base-b (min (* tgt-m 1048576) (quotient cur-b 2)))))
                         ((eq? regime 'critical-survival) base-b)
                         (else (max base-b (* tgt-m 1048576))))))
        (set! g.sync-calls (fx+ g.sync-calls 1))
        (set! g.current-regime regime)
        (set! g.last-fg-floor-mib fg-fl)
        (set! g.last-target-mib tgt-m)
        (set! g.last-target-bytes (if (eq? regime 'nominal) 0 tgt-b))
        (set! b.coexist-regime regime)
        (set! b.lookahead-horizon (if (eq? regime 'nominal) g.nominal-horizon 0))
        (ocm-record-telemetry! 0 1)
        (let ((reclaimed
                (cond
                  ((eq? regime 'nominal) 0)
                  ((eq? regime 'coexist-trim)
                   (set! g.proactive-yields (fx+ g.proactive-yields 1)) (ocm-record-telemetry! 1 1)
                   (%contract-bank-to-budget! gov bank tgt-b 1 #f))
                  ((eq? regime 'pressure-contract)
                   (set! g.pressure-contracts (fx+ g.pressure-contracts 1)) (ocm-record-telemetry! 2 1)
                   (%contract-bank-to-budget! gov bank tgt-b 1 #t))
                  (else
                   (set! g.critical-survivals (fx+ g.critical-survivals 1)) (ocm-record-telemetry! 3 1)
                   (%contract-bank-to-budget! gov bank tgt-b 2 #t)))))
          (when (and (= reclaimed 0) (procedure? b.slab-prewave-refine-fn))
            (b.slab-prewave-refine-fn regime))
          (values regime tgt-m reclaimed))))))

(def (uma-coexist-attach-bank! (gov : uma-coexist-governor) (bank : intent-moe-bank)
                               auto-prewave-sync?: (auto-sync? #t)) => uma-coexist-governor
  (using (b bank :- intent-moe-bank)
    (set! b.coexist-stream-fn (lambda (cb) (uma-coexist-stream-cold-direct! gov cb)))
    (set! b.coexist-prewave-fn (if auto-sync? (lambda (bk) (uma-coexist-sync-telemetry! gov bk)) #f)))
  gov)

(def (uma-coexist-governor-stats (gov : uma-coexist-governor)) => :list
  (using (g gov :- uma-coexist-governor)
    (list (cons 'current-regime g.current-regime) (cons 'last-fg-floor-mib g.last-fg-floor-mib)
          (cons 'last-target-mib g.last-target-mib) (cons 'ring-cap-bytes g.ring-cap-bytes)
          (cons 'active-ring-bytes g.active-ring-bytes) (cons 'file-backed-delta g.file-backed-delta)
          (cons 'total-streamed-bytes g.total-streamed-bytes) (cons 'sync-calls g.sync-calls)
          (cons 'proactive-yields g.proactive-yields) (cons 'pressure-contracts g.pressure-contracts)
          (cons 'critical-survivals g.critical-survivals) (cons 'inplace-demotions g.inplace-demotions)
          (cons 'pressure-unloads g.pressure-unloads) (cons 'deferred-demotions g.deferred-demotions)
          (cons 'bytes-reclaimed g.bytes-reclaimed))))

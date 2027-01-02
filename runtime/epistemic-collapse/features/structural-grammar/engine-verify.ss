;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Structural Grammar Telemetry, Codec/Overlay Adapters, BPE Roundtrip Guard,
;;; Six-Guard CST R0 Verifier, and Canonical Flush Ordering
;;; (`runtime/epistemic-collapse/features/structural-grammar/engine-verify.ss`).

(import :std/interface
        :std/sync/atomic
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        "types.ss"
        "registry.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  make-closure-bpe-codec-iface
  (struct-out asp-marlin-turn-overlay)
  make-asp-marlin-turn-overlay-iface
  verify-bpe-roundtrip-forced-chain
  (struct-out cst-r0-reuse-receipt)
  (struct-out cst-r0-reuse-verdict)
  verify-six-guard-cst-r0-reuse
  (struct-out canonical-flush-stage)
  (struct-out canonical-flush-plan)
  compute-canonical-flush-plan
  verify-canonical-flush-order
  default-lr-structural-telemetry-sink
  lr-structural-telemetry-snapshot
  reset-lr-structural-telemetry!
  structural-grammar-engine-fault-count
  reset-structural-grammar-engine-fault-count!
  %lrs-rec!
  %now-us
  %structural-grammar-engine-record-fault-empty-str!)

(def *structural-grammar-engine-fault-count* (make-atomic-fxbox 0)) (def (structural-grammar-engine-fault-count) => :fixnum (atomic-fxbox-ref *structural-grammar-engine-fault-count* (memory-order acquire))) (def (reset-structural-grammar-engine-fault-count!) => :void (atomic-fxbox-set! *structural-grammar-engine-fault-count* 0 (memory-order release)) (void)) (def (%structural-grammar-engine-record-fault-empty-str! _e) => :string (atomic-fxbox-fetch-add! *structural-grammar-engine-fault-count* 1 (memory-order relaxed)) "")
;; ============================================================================
;; 1. 128B `still` Telemetry Sink
;; ============================================================================

;; Slots:
;;   0=r1-hard-forced-tokens    1=r1-soft-probes
;;   2=pass0-seeds-emitted      3=bpe-roundtrip-rejects
;;   4=r0-six-guard-admits      5=r0-six-guard-rejects
;;   6=hot-path-ipc-calls       7=full-vocab-scans
;;   8=cached-lr-step-max-us    9=persistent-forks
(def default-lr-structural-telemetry-sink
  (make-still-telemetry-sink
    10
    '(lr-r1-hard-forced-tokens
      lr-r1-soft-probes
      lr-pass0-seeds-emitted
      lr-bpe-roundtrip-rejects
      lr-r0-six-guard-admits
      lr-r0-six-guard-rejects
      lr-hot-path-ipc-calls
      lr-full-vocab-scans
      lr-cached-step-max-us
      lr-persistent-forks)))

(def (%lrs-rec! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-lr-structural-telemetry-sink slot delta)
  (void))

(def (lr-structural-telemetry-snapshot) => :list
  (let ((rd (lambda ((i : :fixnum)) => :fixnum
              (let-values (((_c sum _m _l)
                            (telemetry-sink-read-slot default-lr-structural-telemetry-sink i)))
                (:- sum :fixnum))))
        (rm (lambda ((i : :fixnum)) => :fixnum
              (let-values (((_c _s mx _l)
                            (telemetry-sink-read-slot default-lr-structural-telemetry-sink i)))
                (:- mx :fixnum)))))
    `((r1-hard-forced-tokens . ,(rd 0))
      (r1-soft-probes        . ,(rd 1))
      (pass0-seeds-emitted   . ,(rd 2))
      (bpe-roundtrip-rejects . ,(rd 3))
      (r0-six-guard-admits   . ,(rd 4))
      (r0-six-guard-rejects  . ,(rd 5))
      (hot-path-ipc-calls    . ,(rd 6))
      (full-vocab-scans      . ,(rd 7))
      (cached-step-max-us    . ,(rm 8))
      (persistent-forks      . ,(rd 9)))))

(def (reset-lr-structural-telemetry!) => :void
  (telemetry-sink-reset! default-lr-structural-telemetry-sink)
  (void))

(def (%now-us) => :fixnum
  (:- (inexact->exact (truncate (fl* (host-clock-now-s) 1000000.0))) :fixnum))

;; ============================================================================
;; 2. Concrete Interface Implementations (BPE Codec & Immutable Turn Overlay)
;; ============================================================================

(defstruct closure-bpe-codec
  ((encode-fn : :procedure)
   (decode-fn : :procedure))
  final: #t)

(def (%cbc-encode (self : closure-bpe-codec) (text : :string))
  ((closure-bpe-codec-encode-fn self) text))

(def (%cbc-decode (self : closure-bpe-codec) (toks : :list))
  ((closure-bpe-codec-decode-fn self) toks))

(implement BpeCodecIface closure-bpe-codec
  (encode-text   %cbc-encode)
  (decode-tokens %cbc-decode))

(def (make-closure-bpe-codec-iface (encode-fn : :procedure) (decode-fn : :procedure))
  (BpeCodecIface (make-closure-bpe-codec encode-fn decode-fn)))

(defstruct asp-marlin-turn-overlay
  ((scope-symbols-tbl : :t)
   (asp-generation    : :fixnum)
   (knowledge-time    : :fixnum)
   (world-ep          : :fixnum)
   (policy-ep         : :fixnum)
   (dirty-cones-tbl   : :t)
   (tainted-cones-tbl : :t)
   (events-tbl        : :t))
  final: #t)

(def (%amo-frontier (self : asp-marlin-turn-overlay) (scope-key : :string)) => :list
  (let ((tbl (asp-marlin-turn-overlay-scope-symbols-tbl self)))
    (if (hash-table? tbl)
      (let ((hit (or (hash-get tbl scope-key) (hash-get tbl "default"))))
        (if (list? hit) hit '()))
      '())))

(def (%amo-asp-gen (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-asp-generation self))

(def (%amo-kt (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-knowledge-time self))

(def (%amo-world-ep (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-world-ep self))

(def (%amo-policy-ep (self : asp-marlin-turn-overlay)) => :fixnum
  (asp-marlin-turn-overlay-policy-ep self))

(def (%amo-cone-clean? (self : asp-marlin-turn-overlay) (cone-id : :string)) => :boolean
  (let ((tbl (asp-marlin-turn-overlay-dirty-cones-tbl self)))
    (not (and (hash-table? tbl) (hash-get tbl cone-id) #t))))

(def (%amo-taint-clean? (self : asp-marlin-turn-overlay) (cone-id : :string)) => :boolean
  (let ((tbl (asp-marlin-turn-overlay-tainted-cones-tbl self)))
    (not (and (hash-table? tbl) (hash-get tbl cone-id) #t))))

(def (%amo-events (self : asp-marlin-turn-overlay) (cone-id : :string)) => :list
  (let ((tbl (asp-marlin-turn-overlay-events-tbl self)))
    (if (hash-table? tbl)
      (let ((hit (hash-get tbl cone-id)))
        (if (list? hit) hit '()))
      '())))

(implement AspMarlinSnapshotIface asp-marlin-turn-overlay
  (scoped-symbol-frontier %amo-frontier)
  (current-asp-generation %amo-asp-gen)
  (latest-knowledge-time  %amo-kt)
  (world-epoch            %amo-world-ep)
  (policy-epoch           %amo-policy-ep)
  (cone-clean?            %amo-cone-clean?)
  (taint-clean?           %amo-taint-clean?)
  (invalidating-events    %amo-events))

(def (make-asp-marlin-turn-overlay-iface
       (scope-symbols-alist : :list := '())
       (asp-generation : :fixnum := 1)
       (knowledge-time : :fixnum := 100)
       (world-ep : :fixnum := 1)
       (policy-ep : :fixnum := 1)
       (dirty-cones : :list := '())
       (tainted-cones : :list := '())
       (events-alist : :list := '()))
  (let ((stbl (make-hash-table))
        (dtbl (make-hash-table))
        (ttbl (make-hash-table))
        (etbl (make-hash-table)))
    (for-each (lambda (p) (when (pair? p) (hash-put! stbl (car p) (cdr p)))) scope-symbols-alist)
    (for-each (lambda (c) (when (string? c) (hash-put! dtbl c #t))) dirty-cones)
    (for-each (lambda (c) (when (string? c) (hash-put! ttbl c #t))) tainted-cones)
    (for-each (lambda (p) (when (pair? p) (hash-put! etbl (car p) (cdr p)))) events-alist)
    (AspMarlinSnapshotIface
      (make-asp-marlin-turn-overlay
        stbl asp-generation knowledge-time world-ep policy-ep dtbl ttbl etbl))))

;; ============================================================================
;; 3. Exact BPE Roundtrip Guard (`decode(encode(S)) == S`)
;; ============================================================================

(def (verify-bpe-roundtrip-forced-chain (literal-text : :string) bpe-codec) => :list
  (if (or (fx<= (string-length literal-text) 0) (not (BpeCodecIface? bpe-codec)))
    '()
    (:- (with-catch
          (lambda (_e)
            (%lrs-rec! 3 1)
            '())
          (lambda ()
            (let ((toks (BpeCodecIface-encode-text bpe-codec literal-text)))
              (if (and (list? toks) (pair? toks)
                       (let lp ((xs toks))
                         (cond
                           ((null? xs) #t)
                           ((and (fixnum? (car xs)) (fx>= (car xs) 0)) (lp (cdr xs)))
                           (else #f))))
                (let ((decoded (BpeCodecIface-decode-tokens bpe-codec toks)))
                  (if (and (string? decoded) (string=? decoded literal-text))
                    toks
                    (begin
                      (%lrs-rec! 3 1)
                      '())))
                (begin
                  (%lrs-rec! 3 1)
                  '())))))
        :list)))


;; ============================================================================
;; 5. Six-Guard Unified Incremental CST R0 Verifier (`ASP x Marlin` + CST)
;; ============================================================================

(defstruct cst-r0-reuse-receipt
  ((cone-id           : :string)
   (grammar-digest    : :string)
   (cst-subtree-hash  : :string)
   (spec-complete?    : :boolean)
   (clean-cst?        : :boolean)
   (from-0ulp?        : :boolean)
   (world-epoch       : :fixnum)
   (policy-epoch      : :fixnum)
   (asp-gen           : :fixnum)
   (sealed-vt         : :fixnum)
   (sealed-kt         : :fixnum)
   (cached-tokens     : :s32vector))
  final: #t)

(defstruct cst-r0-reuse-verdict
  ((admitted? : :boolean)
   (reason    : :symbol)
   (tokens    : :s32vector))
  final: #t)

;; Each invalidation event is `(cons ev-vt ev-kt)` (two fixnums). Any malformed
;; event entry fails closed (`#t`, invalidating R0 direct emit).
(def (%any-bitemporal-invalidation? (events : :list)
                                    (sealed-vt : :fixnum) (sealed-kt : :fixnum)
                                    (query-vt : :fixnum) (query-kt : :fixnum)) => :boolean
  (let lp ((xs events)) => :boolean
    (cond
      ((null? xs) #f)
      ((let ((ev (car xs)))
         (or (not (pair? ev))
             (not (fixnum? (car ev)))
             (not (fixnum? (cdr ev)))))
       #t)
      ((let ((ev (car xs)))
         (event-invalidates-since? sealed-vt sealed-kt query-vt query-kt
                                   (:- (car ev) :fixnum) (:- (cdr ev) :fixnum)))
       #t)
      (else (lp (cdr xs))))))

(def (verify-six-guard-cst-r0-reuse (receipt : cst-r0-reuse-receipt)
                                    (pinned-snapshot : grammar-turn-snapshot)
                                    asp-overlay) => cst-r0-reuse-verdict
  (let ((reject (lambda ((why : :symbol)) => cst-r0-reuse-verdict
                  (%lrs-rec! 5 1)
                  (make-cst-r0-reuse-verdict #f why '#s32()))))
    (cond
      ((not (AspMarlinSnapshotIface? asp-overlay))
       (reject 'missing-asp-marlin-overlay))
      ((not (and (cst-r0-reuse-receipt-spec-complete? receipt)
                 (eq? (grammar-turn-snapshot-promotion-stage pinned-snapshot) 'r1-hard-certified)))
       (reject 'guard-spec-incomplete))
      ((not (cst-r0-reuse-receipt-clean-cst? receipt))
       (reject 'guard-dirty-cst-subtree))
      ((not (cst-r0-reuse-receipt-from-0ulp? receipt))
       (reject 'guard-non-0ulp-provenance))
      ((not (AspMarlinSnapshotIface-cone-clean? asp-overlay (cst-r0-reuse-receipt-cone-id receipt)))
       (reject 'guard-cone-dirty))
      ((not (AspMarlinSnapshotIface-taint-clean? asp-overlay (cst-r0-reuse-receipt-cone-id receipt)))
       (reject 'guard-tainted-cone))
      ((not (fx= (cst-r0-reuse-receipt-world-epoch receipt)
                 (AspMarlinSnapshotIface-world-epoch asp-overlay)))
       (reject 'guard-world-epoch-mismatch))
      ((not (and (fx= (cst-r0-reuse-receipt-policy-epoch receipt)
                      (AspMarlinSnapshotIface-policy-epoch asp-overlay))
                 (fx= (cst-r0-reuse-receipt-policy-epoch receipt)
                      (grammar-turn-snapshot-policy-epoch pinned-snapshot))))
       (reject 'guard-policy-epoch-mismatch))
      ((not (string=? (cst-r0-reuse-receipt-grammar-digest receipt)
                      (grammar-turn-snapshot-grammar-digest pinned-snapshot)))
       (reject 'guard-grammar-digest-mismatch))
      ((not (fx= (cst-r0-reuse-receipt-asp-gen receipt)
                 (AspMarlinSnapshotIface-current-asp-generation asp-overlay)))
       (reject 'guard-asp-generation-stale))
      ((fx> (AspMarlinSnapshotIface-latest-knowledge-time asp-overlay)
            (cst-r0-reuse-receipt-sealed-kt receipt))
       (reject 'guard-late-knowledge-retraction))
      ((%any-bitemporal-invalidation?
         (AspMarlinSnapshotIface-invalidating-events asp-overlay (cst-r0-reuse-receipt-cone-id receipt))
         (cst-r0-reuse-receipt-sealed-vt receipt)
         (cst-r0-reuse-receipt-sealed-kt receipt)
         (fxmax (cst-r0-reuse-receipt-sealed-vt receipt)
                (AspMarlinSnapshotIface-latest-knowledge-time asp-overlay))
         (fxmax (cst-r0-reuse-receipt-sealed-kt receipt)
                (AspMarlinSnapshotIface-latest-knowledge-time asp-overlay)))
       (reject 'guard-bitemporal-invalidated))
      ((fx<= (s32vector-length (cst-r0-reuse-receipt-cached-tokens receipt)) 0)
       (reject 'guard-empty-cached-span))
      (else
       (%lrs-rec! 4 1)
       (make-cst-r0-reuse-verdict #t 'admitted (cst-r0-reuse-receipt-cached-tokens receipt))))))

;; ============================================================================
;; 6. Canonical Cross-Campaign Flush Ordering (`Tail -> R1-Lazy-Sync -> Wave`)
;; ============================================================================

(defstruct canonical-flush-stage
  ((kind  : :symbol)
   (pos0  : :fixnum)
   (count : :fixnum))
  final: #t)

(defstruct canonical-flush-plan
  ((valid?    : :boolean)
   (reason    : :symbol)
   (stages    : :list)
   (next-pos  : :fixnum))
  final: #t)

(def (compute-canonical-flush-plan (base-pos : :fixnum)
                                   (tail-count : :fixnum)
                                   (r1-sync-count : :fixnum)
                                   (wave-count : :fixnum)) => canonical-flush-plan
  (if (or (fx< base-pos 0) (fx< tail-count 0) (fx< r1-sync-count 0) (fx< wave-count 0))
    (make-canonical-flush-plan #f 'negative-position-or-count '() base-pos)
    (let* ((p0     base-pos)
           (stages '())
           (p1     (if (fx> tail-count 0)
                     (begin
                       (set! stages (cons (make-canonical-flush-stage 'early-exit-tail p0 tail-count) stages))
                       (fx+ p0 tail-count))
                     p0))
           (p2     (if (fx> r1-sync-count 0)
                     (begin
                       (set! stages (cons (make-canonical-flush-stage 'r1-lazy-sync p1 r1-sync-count) stages))
                       (fx+ p1 r1-sync-count))
                     p1))
           (p3     (if (fx> wave-count 0)
                     (begin
                       (set! stages (cons (make-canonical-flush-stage 'bifurcation-wave p2 wave-count) stages))
                       (fx+ p2 wave-count))
                     p2)))
      (make-canonical-flush-plan #t 'ok (reverse stages) p3))))

(def (%flush-stage-rank (kind : :symbol)) => :fixnum
  (cond
    ((eq? kind 'early-exit-tail)  0)
    ((eq? kind 'r1-lazy-sync)     1)
    ((eq? kind 'bifurcation-wave) 2)
    (else -1)))

(def (verify-canonical-flush-order (stages : :list) (expected-base-pos : :fixnum)) => :boolean
  (let lp ((xs stages) (prev-rank -1 :- :fixnum) (cur-pos expected-base-pos :- :fixnum)) => :boolean
    (if (null? xs)
      #t
      (let ((st (car xs)))
        (if (not (canonical-flush-stage? st))
          #f
          (let* ((s    (:- st canonical-flush-stage))
                 (rk   (%flush-stage-rank (canonical-flush-stage-kind s)))
                 (pos0 (canonical-flush-stage-pos0 s))
                 (cnt  (canonical-flush-stage-count s)))
            (if (and (fx>= rk 0)
                     (fx> rk prev-rank)
                     (fx> cnt 0)
                     (fx= pos0 cur-pos))
              (lp (cdr xs) rk (fx+ pos0 cnt))
              #f)))))))

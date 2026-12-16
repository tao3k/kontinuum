;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/cartridge_revocation_coherency_spec.qnt` directly to the
;;; REAL coupled production Gerbil modules:
;;;   - `std/algorithms/proof-carrying-skill-cartridge.ss`
;;;   - `std/algorithms/epistemic-decision-collapse.ss`
;;;
;;; Replays every Quint-generated ITF trace against a live coupled
;;; `(skill-cartridge-bank, epistemic-decision-collapse)` pair with atomic
;;; PackStore snapshot hydration, verifying unified O(1) foreign revocation,
;;; zero PackStore namespace laundering, zero probation bypass, zero zombie
;;; resurrection, zero policy split-brain, and zero native collateral evictions;
;;; plus executes live boundary & multi-thread concurrency probes emitting
;;; structured `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible? RecurrentBarrierServingRegime.)
        (only-in :tao3k/kontinuum/std/protocols/objects clos-gen-cache-fast-fn)
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jbool v)
  (cond
   ((boolean? v) v)
   ((string? v) (string=? v "true"))
   (else (and v #t))))

(def (jset-ints v)
  (let ((raw (and (or (hash-table? v) (pair? v) (object? v)) (jref v "#set"))))
    (map jint
         (cond
          ((vector? raw) (vector->list raw))
          ((list? raw) raw)
          (else '())))))

(def (ints->mask xs)
  (let lp ((rest xs) (acc 0))
    (if (null? rest)
      acc
      (lp (cdr rest) (fxior acc (fxarithmetic-shift-left 1 (car rest)))))))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def +KEY-NATIVE+ 401)
(def +KEY-FOREIGN+ 402)
(def +CONE-NATIVE+ 4) ;; bit 2
(def +CONE-FOREIGN+ 1) ;; bit 0
(def +IFACE-DIGEST+ "sha256:iface-v1")
(def +GRAMMAR-DIGEST+ "sha256:grammar-v1")

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((bank (skill-cartridge-bank-create 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 64 7000))
          (dc   (epistemic-decision-collapse-create 64 0.70))
          (disk-entries '())
          (disk-pol 0)
          (prev-rev 1)
          (prev-pol 1)
          (prev-wep 1)
          (prev-dirty 0)
          (prev-bank-st 0)
          (prev-bank-seq 0)
          (prev-n-occ #f)
          (prev-n-wep 0)
          (prev-n-pol 0)
          (prev-f-occ #f)
          (prev-f-wep 0)
          (prev-f-pol 0)
          (prev-f-rev 0)
          (prev-disk-valid #f)
          (prev-hyd 0)
          (prev-nat-hits 0)
          (prev-for-hits 0))
      (skill-cartridge-bank-attach-collapse! bank dc)
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st           (car xs))
                 (q-rev        (jint (jref st "trueForeignRevEpoch")))
                 (q-dc-rev     (jint (jref st "dcForeignRevEpoch")))
                 (q-pol        (jint (jref st "dcPolicyEpoch")))
                 (q-br-pol     (jint (jref st "bridgePolicyEpoch")))
                 (q-wep        (jint (jref st "dcWorldEpoch")))
                 (q-dirty      (ints->mask (jset-ints (jref st "dcDirtyFacts"))))
                 (q-bank-st    (jint (jref st "bankState")))
                 (q-bank-seq   (jint (jref st "bankSeq")))
                 (q-bank-wact  (jbool (jref st "bankWriterActive")))
                 (q-n-occ      (jbool (jref st "nOcc")))
                 (q-n-wep      (jint (jref st "nWorldEpoch")))
                 (q-n-pol      (jint (jref st "nPolicyEpoch")))
                 (q-f-occ      (jbool (jref st "fOcc")))
                 (q-f-wep      (jint (jref st "fWorldEpoch")))
                 (q-f-pol      (jint (jref st "fPolicyEpoch")))
                 (q-f-ns       (jint (jref st "fNs")))
                 (q-f-rev      (jint (jref st "fRevEpoch")))
                 (q-disk-valid (jbool (jref st "diskValid")))
                 (q-disk-pol   (jint (jref st "diskPolicyEpoch")))
                 (q-disk-nocc  (jbool (jref st "diskNOcc")))
                 (q-disk-nns   (jint (jref st "diskNNs")))
                 (q-disk-nrev  (jint (jref st "diskNRevEpoch")))
                 (q-disk-focc  (jbool (jref st "diskFOcc")))
                 (q-disk-fns   (jint (jref st "diskFNs")))
                 (q-disk-frev  (jint (jref st "diskFRevEpoch")))
                 (q-hyd        (jint (jref st "packstoreHydrations")))
                 (q-nat-hits   (jint (jref st "nativeL0Hits")))
                 (q-for-hits   (jint (jref st "foreignL0Hits"))))
            ;; All Quint adversarial safety counters must remain strictly 0
            (assert-eq! 'q-stale-foreign (jint (jref st "staleForeignServes")) 0)
            (assert-eq! 'q-packstore-launders (jint (jref st "packstoreLaunders")) 0)
            (assert-eq! 'q-zombie-resurrections (jint (jref st "zombieResurrections")) 0)
            (assert-eq! 'q-policy-split-brain (jint (jref st "policySplitBrainServes")) 0)
            (assert-eq! 'q-torn-reads (jint (jref st "tornCartridgeReads")) 0)
            (assert-eq! 'q-native-collateral (jint (jref st "nativeCollateralEvictions")) 0)
            (assert-eq! 'q-policy-sync q-pol q-br-pol)
            (assert-eq! 'q-rev-sync q-rev q-dc-rev)
            (when (fx> idx 0)
              (cond
               ;; 1. Unified O(1) foreign revocation across BOTH bank and attached dc
               ((fx> q-rev prev-rev)
                (assert-eq! 'revoke-unified-step (skill-cartridge-bank-revoke-foreign! bank) q-rev)
                (assert-eq! 'dc-rev-synced (epistemic-decision-collapse-foreign-rev-epoch dc) q-rev))
               ;; 2. Bridge semantic policy hot-reload
               ((fx> q-pol prev-pol)
                (assert-eq! 'policy-reload-step (epistemic-decision-collapse-bump-policy-epoch! dc) q-pol))
               ;; 3. Bridge retract fact 0 (bit 0 added to dirty)
               ((and (fx> q-wep prev-wep) (not (fx= (fxand q-dirty 1) 0)) (fx= (fxand prev-dirty 1) 0))
                (assert-eq! 'bridge-retract-f0 (epistemic-decision-collapse-retract-facts! dc 1) (fx+ q-wep q-hyd)))
               ;; 4. Bridge re-retract fact 0 (already dirty)
               ((and (fx> q-wep prev-wep) (not (fx= (fxand q-dirty 1) 0)) (not (fx= (fxand prev-dirty 1) 0)))
                (assert-eq! 'bridge-retract-f0-idem (epistemic-decision-collapse-retract-facts! dc 1) (fx+ q-wep q-hyd)))
               ;; 5. Bridge mutated reverify fact 0 (dirty bit 0 cleared + bit-epochs[0] stamped)
               ((and (fx> q-wep prev-wep) (fx= (fxand q-dirty 1) 0) (not (fx= (fxand prev-dirty 1) 0)))
                (assert-eq! 'bridge-reverify-mut-f0 (epistemic-decision-collapse-reverify-facts! dc 1 #t) (fx+ q-wep q-hyd)))
               ;; 6. Bank import foreign begin (probation state=1)
               ((and (fx> q-bank-seq prev-bank-seq) (fx= q-bank-st 1))
                (let-values (((ok? status _slot)
                              (skill-cartridge-bank-import!
                                bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 1 #t 10
                                +KEY-FOREIGN+ +CONE-FOREIGN+ 1 9200 "foreign-opt" 0)))
                  (assert-eq! 'bank-import-ok ok? #t)
                  (assert-eq! 'bank-import-probation status 'imported-probation)
                  (assert-eq! 'probation-blocked-fast (skill-cartridge-bank-lookup-fast bank +KEY-FOREIGN+) -2)))
               ;; 7. Bank verify-local & commit (l0-active state=2)
               ((and (fx> q-bank-seq prev-bank-seq) (fx= q-bank-st 2))
                (let-values (((ok? status)
                              (skill-cartridge-bank-verify-local! bank +KEY-FOREIGN+ (lambda (_k _c _t) #t))))
                  (assert-eq! 'bank-verify-ok ok? #t)
                  (assert-eq! 'bank-verify-promoted status 'promoted-l0-active)
                  (assert-eq! 'bank-active-fast (fx>= (skill-cartridge-bank-lookup-fast bank +KEY-FOREIGN+) 0) #t)))
               ;; 8. PackStore restart hydrate (atomic non-laundering hydration)
               ((fx> q-hyd prev-hyd)
                (let* ((wep-before (epistemic-decision-collapse-world-epoch dc))
                       (entries
                         (append
                           (if q-disk-nocc
                             (list (vector +KEY-NATIVE+ +CONE-NATIVE+ wep-before q-disk-pol 0 9500 "native-opt" q-disk-nns q-disk-nrev))
                             '())
                           (if q-disk-focc
                             (list (vector +KEY-FOREIGN+ +CONE-FOREIGN+ wep-before q-disk-pol 1 9200 "foreign-opt" q-disk-fns q-disk-frev))
                             '()))))
                  (let-values (((ok? hyd _skip status)
                                (epistemic-decision-collapse-hydrate-slots-atomic! dc q-pol entries)))
                    (assert-eq! 'packstore-hydrate-ok ok? #t)
                    (assert-eq! 'packstore-hydrate-status status 'hydrated)
                    (let ((want-hyd (fx+ (if q-n-occ 1 0) (if q-f-occ 1 0))))
                      ;; Note: if fact 0/2 mutated on disk vs live, live bit-epochs also block stale entries
                      (assert-eq! 'packstore-hydrate-never-exceeds (fx<= hyd want-hyd) #t))
                    ;; Preserve exact foreign namespace provenance when hydrated
                    (when q-f-occ
                      (let ((f-idx (epistemic-decision-collapse-probe-slot-fast! dc +KEY-FOREIGN+ 7000 +CONE-FOREIGN+)))
                        (when (fx>= f-idx 0)
                          (assert-eq! 'packstore-no-launder-ns (epistemic-decision-collapse-slot-namespace dc f-idx) q-f-ns)
                          (assert-eq! 'packstore-no-launder-rev (epistemic-decision-collapse-slot-rev-epoch dc f-idx) q-f-rev)))))))
               ;; 9. Seed foreign cartridge from bank into collapse slab
               ((and q-f-occ (or (not prev-f-occ) (not (fx= q-f-wep prev-f-wep))
                                 (not (fx= q-f-pol prev-f-pol)) (not (fx= q-f-rev prev-f-rev))))
                (assert-eq! 'seed-foreign-from-bank
                  (skill-cartridge-bank-seed-collapse! bank +KEY-FOREIGN+ dc) #t))
               ;; 10. Seal native slot N into collapse slab
               ((and q-n-occ (or (not prev-n-occ) (not (fx= q-n-wep prev-n-wep))
                                 (not (fx= q-n-pol prev-n-pol))))
                (let ((wep-now (epistemic-decision-collapse-world-epoch dc))
                      (pol-now (epistemic-decision-collapse-policy-epoch dc)))
                  (assert-eq! 'seal-native-slot
                    (epistemic-decision-collapse-seal!
                      dc +KEY-NATIVE+ +CONE-NATIVE+ wep-now pol-now 0 0.95 "native-opt" #f #f #f 0 0)
                    #t)))
               ;; 11. PackStore commit snapshot capture
               ((and q-disk-valid (or (not prev-disk-valid) (not (fx= q-disk-pol disk-pol))))
                (set! disk-pol q-disk-pol)
                (set! disk-entries (list q-disk-nocc q-disk-focc)))
               ;; 12. Native or foreign lookup step
               ((fx> q-nat-hits prev-nat-hits)
                (let-values (((hit? status _w _pf _wt _lv _c _we _pe)
                              (epistemic-decision-collapse-lookup! dc +KEY-NATIVE+ 0.70 #f +CONE-NATIVE+)))
                  (assert-eq! 'native-l0-hit hit? #t)
                  (assert-eq! 'native-l0-status status 'fast-hit)))
               ((fx> q-for-hits prev-for-hits)
                (let-values (((hit? status _w _pf _wt _lv _c _we _pe)
                              (epistemic-decision-collapse-lookup! dc +KEY-FOREIGN+ 0.70 #f +CONE-FOREIGN+)))
                  (assert-eq! 'foreign-l0-hit hit? #t)
                  (assert-eq! 'foreign-l0-status status 'fast-hit)))))
            ;; Global invariant checks on every trace step
            (assert-eq! 'bank-rev-epoch (skill-cartridge-bank-foreign-revocation-epoch bank) q-rev)
            (assert-eq! 'dc-rev-epoch (epistemic-decision-collapse-foreign-rev-epoch dc) q-dc-rev)
            (assert-eq! 'dc-wep-epoch (epistemic-decision-collapse-world-epoch dc) (fx+ q-wep q-hyd))
            (assert-eq! 'dc-pol-epoch (epistemic-decision-collapse-policy-epoch dc) q-pol)
            (assert-eq! 'dc-dirty-mask (epistemic-decision-collapse-dirty-mask dc) q-dirty)
            (assert-eq! 'bank-safe (skill-cartridge-bank-safe? bank) #t)
            (assert-eq! 'dc-safe (epistemic-decision-collapse-safe? dc) #t)
            ;; When foreign is revoked in Quint (`fNs > 0` and `fRevEpoch != dcForeignRevEpoch`),
            ;; real `dc` MUST block foreign lookup while preserving native if eligible!
            (when (and q-f-occ (fx> q-f-ns 0) (not (fx= q-f-rev q-dc-rev)))
              (assert-eq! 'revoked-foreign-blocked-fast
                (fx< (epistemic-decision-collapse-lookup-fast dc +KEY-FOREIGN+ 7000 #f +CONE-FOREIGN+) 0)
                #t))
            (when (and (not q-bank-wact) (fx= q-bank-st 2) (not (fx= (jint (jref st "bankRevEpoch")) q-rev)))
              (assert-eq! 'revoked-bank-blocked-fast
                (skill-cartridge-bank-lookup-fast bank +KEY-FOREIGN+) -3))
            (set! prev-rev q-rev)
            (set! prev-pol q-pol)
            (set! prev-wep q-wep)
            (set! prev-dirty q-dirty)
            (set! prev-bank-st q-bank-st)
            (set! prev-bank-seq q-bank-seq)
            (set! prev-n-occ q-n-occ)
            (set! prev-n-wep q-n-wep)
            (set! prev-n-pol q-n-pol)
            (set! prev-f-occ q-f-occ)
            (set! prev-f-wep q-f-wep)
            (set! prev-f-pol q-f-pol)
            (set! prev-f-rev q-f-rev)
            (set! prev-disk-valid q-disk-valid)
            (set! prev-hyd q-hyd)
            (set! prev-nat-hits q-nat-hits)
            (set! prev-for-hits q-for-hits)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Rejects negative `namespace-id` (no laundering into host-native `ns=0`),
;; rejects negative `winner-idx`, rejects capacity overflow, and enforces
;; capability confinement, seal integrity, probation blocking, and zero native
;; collateral evictions on unified foreign revocation.
(def (run-negative-ns-reject-and-pow2-guard-probe!)
  (let ((caught? #f))
    (with-catch
      (lambda (_e) (set! caught? #t))
      (lambda ()
        (skill-cartridge-bank-create 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 (fxarithmetic-shift-left 1 51))))
    (assert-eq! 'bank-pow2-overflow-rejected caught? #t))
  (let ((bank (skill-cartridge-bank-create 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 32 7000))
        (dc   (epistemic-decision-collapse-create 32 0.70)))
    (assert-eq! 'bank-cap-32 (skill-cartridge-bank-cap bank) 32)
    (assert-eq! 'dc-cap-32 (epistemic-decision-collapse-cap dc) 32)
    (assert-eq! 'cap-subset-ok (cartridge-cap-subset? 3 3) #t)
    (assert-eq! 'cap-subset-escalate (cartridge-cap-subset? 7 3) #f)
    (assert-eq! 'cap-subset-neg (cartridge-cap-subset? -1 3) #f)
    (assert-eq! 'seal-valid-ok
      (cartridge-portable-seal-valid? 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ #t 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+) #t)
    (assert-eq! 'seal-invalid-sig
      (cartridge-portable-seal-valid? 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ #f 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+) #f)
    ;; Negative namespace-id MUST be rejected (never clamped to host-native 0!)
    (let-values (((ok? status slot)
                  (skill-cartridge-bank-import! bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 -1 #t 1 901 1 0 9500 "bad-ns" 0)))
      (assert-eq! 'neg-ns-rejected ok? #f)
      (assert-eq! 'neg-ns-status status 'invalid-namespace)
      (assert-eq! 'neg-ns-slot slot -1))
    ;; Negative winner-idx MUST be rejected
    (let-values (((ok? status _slot)
                  (skill-cartridge-bank-import! bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 2 #t 1 902 1 -1 9500 "bad-win" 0)))
      (assert-eq! 'neg-winner-rejected ok? #f)
      (assert-eq! 'neg-winner-status status 'invalid-winner))
    ;; Foreign import stays in probation until verify-local!; native stays active across revoke
    (let-values (((ok? st _sl)
                  (skill-cartridge-bank-import! bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 7 #t 1 910 1 1 9300 "for" 0)))
      (assert-eq! 'for-import-ok ok? #t)
      (assert-eq! 'for-import-st st 'imported-probation))
    (let-values (((ok? st _ns _lp _c _w _pbp _wt) (skill-cartridge-bank-lookup bank 910)))
      (assert-eq! 'probation-lookup-blocked ok? #f)
      (assert-eq! 'probation-lookup-status st 'probation-blocked))
    (let-values (((ok? st) (skill-cartridge-bank-verify-local! bank 910 (lambda (_k _c _t) #t))))
      (assert-eq! 'for-verify-ok ok? #t)
      (assert-eq! 'for-verify-st st 'promoted-l0-active))
    (assert-eq! 'native-seal
      (epistemic-decision-collapse-seal! dc 911 4 1 1 2 0.96 "nat" #f #f #f 0 0) #t)
    (assert-eq! 'for-seed (skill-cartridge-bank-seed-collapse! bank 910 dc) #t)
    (assert-eq! 'revoke-bump (skill-cartridge-bank-revoke-foreign! bank) 2)
    (assert-eq! 'for-blocked-in-dc
      (epistemic-decision-collapse-lookup-fast dc 910 7000 #f 1) +EDC-FAST-FOREIGN-REVOKED+)
    (assert-eq! 'nat-preserved-in-dc
      (epistemic-decision-collapse-lookup-fast dc 911 7000 #f 4) 2)
    ;; Full `lookup!` must reject `key <= 0` fail-closed while serving valid positive key `911`
    (let-values (((hit? st _w _pf _wt _lv _c _we _pe)
                  (epistemic-decision-collapse-lookup! dc 0 0.70 #f 4)))
      (assert-eq! 'zero-key-lookup-miss hit? #f)
      (assert-eq! 'zero-key-lookup-status st 'contaminated-or-invalid))
    (let-values (((hit? st win _pf _wt _lv _c _we _pe)
                  (epistemic-decision-collapse-lookup! dc 911 0.70 #f 4)))
      (assert-eq! 'pos-key-lookup-hit hit? #t)
      (assert-eq! 'pos-key-lookup-status st 'fast-hit)
      (assert-eq! 'pos-key-lookup-winner win 2))
    (assert-eq! 'bank-safe-boundary (skill-cartridge-bank-safe? bank) #t))
  (displayln "[REFUTE-PROBE] kind=boundary id=cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard"))

;; Live Red-Team Concurrency Probe:
;; Concurrent `skill-cartridge-bank-revoke-foreign!` vs `seed-collapse!`,
;; `attach-collapse!`, and `lookup`: verifies zero revoked foreign cartridges are
;; laundered with post-revocation epochs and attached collapse slabs stay synced.
(def (run-concurrent-revoke-vs-seed-and-lookup-probe!)
  (let trial ((t 0))
    (when (fx< t 16)
      (let* ((bank (skill-cartridge-bank-create 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 64 7000))
             (dc   (epistemic-decision-collapse-create 64 0.70))
             (go   (make-atomic-fxbox 0))
             (bad  (make-atomic-fxbox 0)))
        (let-values (((ok? _st _sl)
                      (skill-cartridge-bank-import! bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 5 #t 1 501 1 1 9400 "f" 0)))
          (assert-eq! 'conc-import ok? #t))
        (let-values (((ok? _st) (skill-cartridge-bank-verify-local! bank 501 (lambda (_k _c _t) #t))))
          (assert-eq! 'conc-verify ok? #t))
        (let ((t-rev
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                      (skill-cartridge-bank-revoke-foreign! bank)))))
              (t-seed
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                      (skill-cartridge-bank-seed-collapse! bank 501 dc)))))
              (t-look
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                      (let lp ((i 0))
                        (when (fx< i 120)
                          (let-values (((ok? st ns lp-cnt _c _w _pbp _wt) (skill-cartridge-bank-lookup bank 501)))
                            (when (and ok? (or (not (eq? st 'l0-active)) (fx< lp-cnt 1) (not (fx= ns 5))))
                              (atomic-fxbox-fetch-add! bad 1 (memory-order relaxed))))
                          (lp (fx+ i 1)))))))))
          (atomic-fxbox-set! go 1 (memory-order release))
          (thread-join! t-rev)
          (thread-join! t-seed)
          (thread-join! t-look))
        (assert-eq! 'conc-zero-bad-lookups (atomic-fxbox-ref bad (memory-order acquire)) 0)
        ;; After both revoke and seed have joined: dc MUST be synced to epoch 2 AND
        ;; slot 501 (imported at epoch 1) MUST NOT be active in bank OR in dc (zero laundering!).
        (assert-eq! 'conc-bank-rev-2 (skill-cartridge-bank-foreign-revocation-epoch bank) 2)
        (assert-eq! 'conc-bank-slot-blocked (skill-cartridge-bank-lookup-fast bank 501) -3)
        (let ((dc-res (epistemic-decision-collapse-lookup-fast dc 501 7000 #f 1)))
          (assert-eq! 'conc-dc-zero-laundering (fx< dc-res 0) #t))
        (assert-eq! 'conc-bank-safe (skill-cartridge-bank-safe? bank) #t)
        (assert-eq! 'conc-dc-safe (epistemic-decision-collapse-safe? dc) #t))
      (trial (fx+ t 1))))
  (displayln "[REFUTE-PROBE] kind=concurrency id=cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup"))

(def (main . args)
  (when (null? args)
    (fail! "usage: cartridge-revocation-coherency-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-negative-ns-reject-and-pow2-guard-probe!)
  (run-concurrent-revoke-vs-seed-and-lookup-probe!)
  (let* ((rcache (make-cartridge-regime-cache))
         (rfn    (clos-gen-cache-fast-fn rcache)))
    (assert-eq! 'regime-cache-rb-foreign-2 (rfn RecurrentBarrierServingRegime. 1 2) #t)
    (assert-eq! 'regime-cache-rb-foreign-1 (rfn RecurrentBarrierServingRegime. 1 1) #f))
  (assert-eq! 'edc-contract-ok
    (engine-contract-admissible? EpistemicDecisionCollapseEngine.
      '((slot-world-epoch . 2) (max-cone-bit-epoch . 1))) #t)
  (assert-eq! 'edc-contract-reject-behind
    (engine-contract-admissible? EpistemicDecisionCollapseEngine.
      '((slot-world-epoch . 1) (max-cone-bit-epoch . 2))) #f)
  ;; Deep-hunt boundary checks: lazy verify-local! revoke marking, multi-proof fast lookup,
  ;; foreign-revoked EDC lookup!, and positive-pbp atomic hydration
  (let ((bank (skill-cartridge-bank-create 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 64 7000))
        (dc   (epistemic-decision-collapse-create 64 0.70)))
    (let-values (((ok? _st sl)
                  (skill-cartridge-bank-import! bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 5 #t 1 701 1 1 9400 "f" 0)))
      (assert-eq! 'deep-import-foreign ok? #t)
      (skill-cartridge-bank-revoke-foreign! bank)
      (let-values (((vok? vst) (skill-cartridge-bank-verify-local! bank 701 (lambda (_k _c _t) #t))))
        (assert-eq! 'deep-verify-revoked-ok vok? #f)
        (assert-eq! 'deep-verify-revoked-st vst 'foreign-revoked)
        (assert-eq! 'deep-slot-state-revoked
          (u64vector-ref {slab-vector bank} (fx+ 15 (fxarithmetic-shift-left sl 4) 1))
          +PCC-STATE-REVOKED+)))
    (let-values (((ok? _st _sl)
                  (skill-cartridge-bank-import! bank 1 +IFACE-DIGEST+ +GRAMMAR-DIGEST+ 3 0 #t 1 702 1 1 9500 "n" 2)))
      (assert-eq! 'deep-import-nat-2proofs ok? #t)
      (assert-eq! 'deep-lookup-fast-2proofs (fx>= (skill-cartridge-bank-lookup-fast bank 702) 0) #t))
    (assert-eq! 'deep-edc-seal-foreign
      (epistemic-decision-collapse-seal! dc 703 1 1 1 1 0.95 "f3" #f #f #f 5 1) #t)
    (epistemic-decision-collapse-sync-foreign-rev-epoch! dc 2)
    (let-values (((hit? st _w _p _t _l _c _we _pe)
                  (epistemic-decision-collapse-lookup! dc 703 0.70 #f 2)))
      (assert-eq! 'deep-edc-lookup-revoked-hit hit? #f)
      (assert-eq! 'deep-edc-lookup-revoked-st st 'foreign-revoked))
    (let-values (((hok? hyd _skip hst)
                  (epistemic-decision-collapse-hydrate-slots-atomic! dc 1 (list (vector 704 1 1 1 1 9200 "h4")))))
      (assert-eq! 'deep-edc-hydrate-ok hok? #t)
      (assert-eq! 'deep-edc-hydrate-count hyd 1)
      (assert-eq! 'deep-edc-hydrate-st hst 'hydrated)))
  (displayln "CONFORMANCE-OK"))

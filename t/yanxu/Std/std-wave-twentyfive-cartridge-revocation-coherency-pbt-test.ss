;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-25 (Ceiling XLII / Defects M41a-M41e) Hygienic `Std.Testing`
;;; POO PBT, O(1) Complexity, Actor-Fanout Seqlock, Non-Laundering PackStore &
;;; Cross-Plane Bridge Coherency Suite
;;; (`t/yanxu/Std/std-wave-twentyfive-cartridge-revocation-coherency-pbt-test.ss`).

(import :std/test
        :std/interface
        :std/os/pid
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/types/objects
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/server/http-plane/decision-collapse-coordinator)

(export wave-twentyfive-cartridge-revocation-coherency-pbt-test
        wave-twentyfive-bridge-packstore-and-fanout-seqlock-test)

(def (%mk-tmp-dir (tag : :string)) => :string
  (let ((d (string-append "/tmp/kont_w18_" tag "_" (number->string (getpid)) "_"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0)))))))
    (create-directory* d)
    d))

(def (%rm-rf-dir! (dir : :string))
  (with-catch (lambda (_e) #f)
    (lambda ()
      (when (file-exists? dir)
        (for-each (lambda (f)
                    (with-catch (lambda (_e) #f)
                      (lambda () (delete-file (string-append dir "/" f)))))
                  (directory-files dir))
        (delete-directory dir)))))

(define-algorithm-spec CartridgeRevocationCoherencySpec. [AlgorithmVerificationSpec.]
  (engine: ProofCarryingSkillCartridgeEngine.)
  (feature: 'proof-carrying-skill-cartridge)
  (zero-ulp?: #t)

  (properties
    ;; REQ-LCRC-1: O(1) foreign revocation fences BOTH bank AND attached collapse slab
    ;; with 0 stale foreign serves and 0 host-native collateral evictions.
    (property "unified-foreign-revocation-no-escape-and-zero-native-collateral" (spec)
      (trials: 120)
      (seed: 18001)
      ((ns-f (gen-fixnum-range 1 500))
       (b-f  (gen-fixnum-range 0 24))
       (b-n  (gen-fixnum-range 25 50))
       (kf   (gen-fixnum-range 1000 50000))
       (kn   (gen-fixnum-range 60000 110000)))
      (let* ((cap-all (fxior +PCC-CAP-READ-AST+ +PCC-CAP-PURE-DECISION+))
             (bank    (skill-cartridge-bank-create 18 "iface-w18" "gram-w18" cap-all 64 7500))
             (dc      (epistemic-decision-collapse-create 64 0.75))
             (cf      (fxarithmetic-shift-left 1 b-f))
             (cn      (fxarithmetic-shift-left 1 b-n)))
        ;; Import & verify foreign cartridge (ns-f > 0) and host-native cartridge (ns = 0)
        (let-values (((okf stf _if) (skill-cartridge-bank-import! bank 18 "iface-w18" "gram-w18" cap-all ns-f #t 99 kf cf 1 9200 "foreign-win" 0))
                     ((okn stn _in) (skill-cartridge-bank-import! bank 18 "iface-w18" "gram-w18" cap-all 0 #t 5 kn cn 0 9500 "native-win" 1)))
          (let-values (((vf _vs) (skill-cartridge-bank-verify-local! bank kf (lambda (_k _c _t) #t))))
            (let ((sf (skill-cartridge-bank-seed-collapse! bank kf dc))
                  (sn (skill-cartridge-bank-seed-collapse! bank kn dc)))
              (let-values (((hf1 _st1 _w1 _p1 _t1 _l1 _c1 _we1 _pe1) (epistemic-decision-collapse-lookup! dc kf 0.5 #f cf))
                           ((hn1 _st2 _w2 _p2 _t2 _l2 _c2 _we2 _pe2) (epistemic-decision-collapse-lookup! dc kn 0.5 #f cn)))
                ;; Single O(1) revoke-foreign! MUST fence BOTH bank AND dc!
                (let ((new-rev (skill-cartridge-bank-revoke-foreign! bank)))
                  (let-values (((hf2 stf2 _w3 _p3 _t3 _l3 _c3 _we3 _pe3) (epistemic-decision-collapse-lookup! dc kf 0.5 #f cf))
                               ((hn2 stn2 _w4 _p4 tn4 _l4 _c4 _we4 _pe4) (epistemic-decision-collapse-lookup! dc kn 0.5 #f cn)))
                    (let ((bfast (skill-cartridge-bank-lookup-fast bank kf))
                          (bnat  (skill-cartridge-bank-lookup-fast bank kn))
                          (dfast (epistemic-decision-collapse-probe-slot-fast! dc kf 5000 cf))
                          (dnat  (epistemic-decision-collapse-probe-slot-fast! dc kn 5000 cn))
                          (lfast (epistemic-decision-collapse-lookup-fast dc kf 5000 #f cf))
                          (lnat  (epistemic-decision-collapse-lookup-fast dc kn 5000 #f cn)))
                      (and okf (eq? stf 'imported-probation)
                           okn (eq? stn 'l0-active)
                           vf sf sn
                           hf1 hn1
                           (fx= new-rev 2)
                           (fx= (epistemic-decision-collapse-foreign-rev-epoch dc) 2)
                           (not hf2) (eq? stf2 'foreign-revoked)
                           (fx= bfast -3) (fx= dfast -1)
                           (fx= lfast +EDC-FAST-FOREIGN-REVOKED+)
                           hn2 (eq? stn2 'fast-hit) (string=? tn4 "native-win")
                           (fx>= bnat 0) (fx>= dnat 0) (fx= lnat 0)))))))))))

    ;; REQ-LCRC-2: PackStore preserves (ns, rev-epoch) without laundering foreign -> native
    ;; and rejects revoked foreign entries on cold-start hydration.
    (property "packstore-preserves-foreign-provenance-and-blocks-laundering" (spec)
      (trials: 24)
      (seed: 18002)
      ((ns-f (gen-fixnum-range 2 400))
       (kf   (gen-fixnum-range 2000 30000))
       (kn   (gen-fixnum-range 40000 80000)))
      (let* ((dir (%mk-tmp-dir "pbt_ps"))
             (dc1 (epistemic-decision-collapse-create 64 0.75))
             (dc2 (epistemic-decision-collapse-create 64 0.75))
             (dc3 (epistemic-decision-collapse-create 64 0.75)))
        (unwind-protect
          (let* ((sf (epistemic-decision-collapse-seal! dc1 kf 1 1 1 1 0.91 "foreign-v" #f #f #f ns-f 1))
                 (sn (epistemic-decision-collapse-seal! dc1 kn 4 1 1 0 0.96 "native-v" #f #f #f 0 0))
                 (cr (decision-packstore-commit! dir dc1 "qwen-w18" "bilinear"))
                 ;; Cold hydrate on matching foreign-rev-epoch=1: both hydrate, ns preserved!
                 (h2 (decision-packstore-hydrate! dir dc2 "qwen-w18" "bilinear"))
                 (s2f (epistemic-decision-collapse-probe-slot-fast! dc2 kf 5000 1))
                 (s2n (epistemic-decision-collapse-probe-slot-fast! dc2 kn 5000 4))
                 (ns2f (if (fx>= s2f 0) (epistemic-decision-collapse-slot-namespace dc2 s2f) -1))
                 ;; Revoke foreign on dc2 AFTER hydrate -> foreign slot MUST be blocked!
                 (_rv2 (epistemic-decision-collapse-revoke-foreign! dc2))
                 (s2f-after (epistemic-decision-collapse-probe-slot-fast! dc2 kf 5000 1))
                 (s2n-after (epistemic-decision-collapse-probe-slot-fast! dc2 kn 5000 4))
                 ;; Cold hydrate into dc3 whose foreign-rev-epoch is already 2 -> foreign REJECTED!
                 (_rv3 (epistemic-decision-collapse-revoke-foreign! dc3))
                 (h3 (decision-packstore-hydrate! dir dc3 "qwen-w18" "bilinear"))
                 (s3f (epistemic-decision-collapse-probe-slot-fast! dc3 kf 5000 1))
                 (s3n (epistemic-decision-collapse-probe-slot-fast! dc3 kn 5000 4)))
            (and sf sn
                 (decision-packstore-commit-receipt-ok? cr)
                 (fx= (decision-packstore-commit-receipt-entries cr) 2)
                 (decision-packstore-hydrate-receipt-ok? h2)
                 (fx= (decision-packstore-hydrate-receipt-hydrated-count h2) 2)
                 (fx>= s2f 0) (fx>= s2n 0)
                 ;; Non-laundering invariant: foreign slot retained exact ns-f > 0!
                 (fx= ns2f ns-f)
                 (fx= s2f-after -1) (fx>= s2n-after 0)
                 ;; Revoked foreign rejected at cold hydrate; native preserved!
                 (decision-packstore-hydrate-receipt-ok? h3)
                 (fx= (decision-packstore-hydrate-receipt-hydrated-count h3) 1)
                 (fx= (decision-packstore-hydrate-receipt-skipped-dirty h3) 1)
                 (fx= s3f -1) (fx>= s3n 0)))
          (%rm-rf-dir! dir)))))

  (complexity
    (complexity-law "seqlock-cartridge-bank-lookup-fast-is-o-const" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let* ((cap-all (fxior +PCC-CAP-READ-AST+ +PCC-CAP-PURE-DECISION+))
               (bank (skill-cartridge-bank-create 18 "iface" "gram" cap-all (fxmax 64 (fx* n 4)) 7500)))
          (let lp ((i 1))
            (when (fx<= i n)
              (skill-cartridge-bank-import! bank 18 "iface" "gram" cap-all 0 #t 1 (fx* i 17) 1 0 9100 "ok" 1)
              (lp (fx+ i 1))))
          (cons bank (fx* (fxquotient n 2) 17))))
      (op: (fx _n)
        (let ((bank (car fx)) (k (cdr fx)))
          (let lp ((r 0) (acc 0))
            (if (fx>= r 200) acc
              (lp (fx+ r 1) (fx+ acc (skill-cartridge-bank-lookup-fast bank k)))))))
      (samples: 5)
      (max-slope: 0.45))))

(define-algorithm-test-suite wave-twentyfive-cartridge-revocation-coherency-pbt-test
  "Wave-25 M41a/M41b Proof-Carrying Cartridge & PackStore PBT + O(1)"
  CartridgeRevocationCoherencySpec.)

(def wave-twentyfive-bridge-packstore-and-fanout-seqlock-test
  (test-suite "Wave-25 M41b/M41c/M41d Bridge Coherency, Seqlock Actor-Fanout & Zero-Any Std"
    (test-case "REQ-LCRC-3: PostBandwidthLiveBridge mutated reverify & semantic policy reload propagate to dc"
      (let* ((br    (epistemic-bridge-create))
             (dc    (epistemic-decision-collapse-create 64 0.75))
             (mu    (make-completion-fifo-gate 'w18-br-obs))
             (obsid (gensym 'w18-obs))
             (evts  '())
             (mA    (decision-collapse-fact-labels->cone-mask '("node_alpha")))
             (mB    (decision-collapse-fact-labels->cone-mask '("node_beta")))
             (kA    (decision-collapse-canonical-key "a" "d" "qA" '("x" "y") "m" "bilinear" 1))
             (kB    (decision-collapse-canonical-key "a" "d" "qB" '("x" "y") "m" "bilinear" 1)))
        (unwind-protect
          (begin
            (decision-collapse-attach-bridge-observer!
              obsid mu dc (lambda () #f)
              (lambda (op) (set! evts (cons op evts))))
            (check (epistemic-decision-collapse-seal! dc kA mA 1 1 0 0.94 "A-old" #f #f) => #t)
            (check (epistemic-decision-collapse-seal! dc kB mB 1 1 1 0.95 "B-keep" #f #f) => #t)
            ;; 1. Retract + Mutated Reverify through live bridge -> ZERO zombie on A, B preserved!
            (let-values (((bmask _inv _ep) (epistemic-on-fact-mutation! br "node_alpha" #f)))
              (check (fx= bmask mA) => #t)
              (check (epistemic-reverify-cone! br bmask #t #t) => #t))
            (let-values (((hA stA _w1 _p1 _t1 _l1 _c1 _we1 _pe1) (epistemic-decision-collapse-lookup! dc kA 0.5 #f mA))
                         ((hB stB _w2 _p2 tB _l2 _c2 _we2 _pe2) (epistemic-decision-collapse-lookup! dc kB 0.5 #f mB)))
              (check hA => #f)
              (check stA => 'cone-epoch-stale)
              (check hB => #t)
              (check stB => 'fast-hit)
              (check tB => "B-keep"))
            ;; 2. Semantic config hot-reload on live bridge -> policy-epoch propagates to dc!
            (let ((pe0 (epistemic-decision-collapse-policy-epoch dc)))
              (check (epistemic-hot-reload-config! br #f 1 32) => 'applied)
              (check (fx> (epistemic-decision-collapse-policy-epoch dc) pe0) => #t)
              (let-values (((hB2 stB2 _w3 _p3 _t3 _l3 _c3 _we3 _pe3)
                            (epistemic-decision-collapse-lookup! dc kB 0.5 #f mB)))
                (check hB2 => #f)
                (check stB2 => 'policy-stale)))
            (check (and (memq 'retract evts) (memq 'reverify-mutated evts) (memq 'policy-bump evts)) ? values))
          (decision-collapse-detach-bridge-observer! obsid))))

    (test-case "REQ-LCRC-4: StillSlabIface & Actor-Fanout concurrent seqlock stress on skill-cartridge-bank"
      (let* ((cap-all (fxior +PCC-CAP-READ-AST+ +PCC-CAP-PURE-DECISION+))
             (bank    (skill-cartridge-bank-create 18 "iface-fanout" "gram-fanout" cap-all 128 7500))
             (dc      (epistemic-decision-collapse-create 128 0.75))
             (slab-if (StillSlabIface bank))
             (torn-bx (make-atomic-fxbox 0))
             (done-bx (make-atomic-fxbox 0)))
        (check (StillSlabIface-pad-words slab-if) => +PCC-SLAB-PAD-WORDS+)
        (check (StillSlabIface-stride-words slab-if) => +PCC-SLAB-STRIDE-WORDS+)
        (check (fx>= (StillSlabIface-byte-footprint slab-if) (fx* 128 128)) => #t)
        (decision-collapse-attach-cartridge-bank! bank dc)
        ;; Pre-seed host-native entry 9001
        (skill-cartridge-bank-import! bank 18 "iface-fanout" "gram-fanout" cap-all 0 #t 5 9001 1 0 9500 "native-ok" 1)
        ;; Launch 3 concurrent reader threads + 1 writer/revoker thread under Actor-Fanout
        (let* ((readers
                (map (lambda (_tid)
                       (thread-start!
                         (make-thread
                           (lambda ()
                             (let lp ((i 0))
                               (when (fx< i 2000)
                                 (let-values (((act? _st ns lp-cnt _c w pbp txt)
                                               (skill-cartridge-bank-lookup bank 9001)))
                                   (when (or (not act?) (not (fx= ns 0)) (fx< lp-cnt 1)
                                             (not (fx= w 0)) (not (fx= pbp 9500))
                                             (not (string=? txt "native-ok")))
                                     (atomic-fxbox-fetch-add! torn-bx 1 (memory-order relaxed))))
                                 (skill-cartridge-bank-lookup-fast bank 9002)
                                 (lp (fx+ i 1))))
                             (atomic-fxbox-fetch-add! done-bx 1 (memory-order release))))))
                     '(1 2 3)))
               (writer
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let lp ((i 0))
                        (when (fx< i 400)
                          (skill-cartridge-bank-import! bank 18 "iface-fanout" "gram-fanout" cap-all 7 #t 9 9002 2 1 9100 "for-v" 0)
                          (skill-cartridge-bank-verify-local! bank 9002 (lambda (_k _c _t) #t))
                          (decision-collapse-seed-from-cartridge! bank 9002 dc)
                          (when (fx= (fxremainder i 40) 0)
                            (decision-collapse-revoke-foreign-cartridges! bank))
                          (lp (fx+ i 1)))))))))
          (thread-join! writer)
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref torn-bx (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref done-bx (memory-order acquire)) => 3)
          (check (skill-cartridge-bank-safe? bank) => #t)
          (check (epistemic-decision-collapse-safe? dc) => #t))))

    (test-case "REQ-LCRC-5: Zero-Any sealed Std.Protocols, Std.Codec, Cartridge & Coordinator contracts"
      (check (element? ProofCarryingSkillCartridgeEngineContract ProofCarryingSkillCartridgeEngine.) => #t)
      (check (element? EpistemicDecisionCollapseEngineContract EpistemicDecisionCollapseEngine.) => #t)
      (check (element? EpistemicDecisionPackStoreContract EpistemicDecisionPackStore.) => #t)
      (check (element? DecisionCollapseCoordinatorContract DecisionCollapseCoordinator.) => #t))))

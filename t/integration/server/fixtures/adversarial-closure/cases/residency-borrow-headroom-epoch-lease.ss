;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: Residency Borrow, Headroom Conservation & Epoch Lease
;;; (`REQ-DELC-12`, `RT-15 .. RT-21`).

(import :std/test
        :std/sync/threads
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/residency/features/residency-guard/objects
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/emmu-kv/delc-jtms-superposition
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra)

(export residency-borrow-headroom-epoch-lease-test)

(def residency-borrow-headroom-epoch-lease-test
  (test-suite "Adversarial Fixture: Residency Borrow, Headroom & Epoch Lease (REQ-DELC-12)"

    (test-case "RT-15: RAII wave-borrow pinning prevents Use-After-Hibernate & Use-After-Condense"
      (let* ((gov (make-memory-floor-governor 32768 SingleMachineFiveGigFloorPolicy.
                                              live-avail-mib: 22000))
             (aux (make-floor-model-spec 'aux-4b 'aux-decision 1200 400 200 2400))
             (pri (make-floor-model-spec 'pri-27b 'primary 2000 1800 400 18000)))
        (check (floor-governor-register-delc-slab! gov 'cold-kv 'liquid 600 #f #f) => #t)
        (check (floor-governor-register-overclock-pool! gov 'oc-leaf 400 256) => #t)
        (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov aux)) => #t)

        ;; Pin ALL three targets via active wave borrows
        (check (floor-governor-acquire-wave-borrow! gov 'delc-slab 'cold-kv) => #t)
        (check (floor-governor-acquire-wave-borrow! gov 'overclock 'oc-leaf) => #t)
        (check (floor-governor-acquire-wave-borrow! gov 'model 'aux-4b) => #t)

        ;; Premature model release while borrowed MUST fail closed
        (check (floor-governor-release-model! gov 'aux-4b) => #f)

        ;; Full 4-stage reclaim ladder MUST reclaim 0 MiB while all resources are borrowed
        (let-values (((rec trace) (floor-governor-run-reclaim-ladder! gov 2000 #t)))
          (check rec => 0)
          (check trace => '()))

        ;; Release borrows -> now primary admission succeeds via deterministic 4-stage reclaim
        (check (floor-governor-release-wave-borrow! gov 'delc-slab 'cold-kv) => #t)
        (check (floor-governor-release-wave-borrow! gov 'overclock 'oc-leaf) => #t)
        (check (floor-governor-release-wave-borrow! gov 'model 'aux-4b) => #t)
        (let ((v (floor-governor-admit-model! gov pri)))
          (check (floor-admission-verdict-admitted? v) => #t)
          (check (fx> (floor-admission-verdict-reclaimed-mib v) 0) => #t))

        ;; Borrowing a hibernated aux model MUST fail closed (#f)
        (check (floor-governor-acquire-wave-borrow! gov 'model 'aux-4b) => #f)
        (floor-governor-close! gov)))

    (test-case "RT-16: Conserved live-avail headroom debit prevents consecutive OS-reserve double-spend"
      ;; 32 GiB host, 31% OS reserve = 10159 MiB; live-avail = 12000 -> exact 1841 MiB OS headroom.
      (let* ((gov  (make-memory-floor-governor 32768 SingleMachineCoResidencyFloorPolicy.
                                               live-avail-mib: 12000))
             (aux  (make-floor-model-spec 'aux-a 'aux-decision 1000 0 500 2000))
             (pri  (make-floor-model-spec 'pri-b 'primary 1000 0 500 4000))
             (v1   (floor-governor-admit-model! gov aux))
             (s1   (floor-governor-snapshot gov)))
        (check (floor-admission-verdict-admitted? v1) => #t)
        (check (hash-get s1 "live_avail_mib") => 10500)
        ;; 2nd 1500 MiB admit without new OS telemetry would leave 10500 - 1500 = 9000 < 10159!
        ;; Even if Stage 4 hibernates aux-a (crediting 1500 back -> 12000), test slab double-spend:
        (check (floor-governor-register-delc-slab! gov 'slab-overspend 'liquid 600 #f #f) => #f)
        (check (floor-governor-register-overclock-pool! gov 'oc-overspend 600 64) => #f)
        ;; Small 300 MiB slab fits (10500 - 300 = 10200 >= 10159)
        (check (floor-governor-register-delc-slab! gov 'slab-ok 'liquid 300 #f #f) => #t)
        (check (hash-get (floor-governor-snapshot gov) "live_avail_mib") => 10200)
        ;; Next 300 MiB slab MUST fail (10200 - 300 = 9900 < 10159)
        (check (floor-governor-register-delc-slab! gov 'slab-fail2 'liquid 300 #f #f) => #f)
        ;; Releasing aux-a credits 1500 back (10200 + 1500 = 11700), now pri fits!
        (check (floor-governor-release-model! gov 'aux-a) => #t)
        (check (hash-get (floor-governor-snapshot gov) "live_avail_mib") => 11700)
        (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov pri)) => #t)
        (floor-governor-close! gov)))

    (test-case "RT-17: aux-decision rehydration strictly requires nominal OS pressure and headroom"
      (let* ((gov (make-memory-floor-governor 32768 SingleMachineCoResidencyFloorPolicy.
                                              live-avail-mib: 22000))
             (aux (make-floor-model-spec 'aux-r 'aux-decision 1200 0 300 2200)))
        (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov aux)) => #t)
        (let-values (((rec _tr) (floor-governor-run-reclaim-ladder! gov 1500 #t)))
          (check rec => 1500))
        ;; Under 'warn pressure, rehydrate MUST fail closed!
        (floor-governor-update-live-telemetry! gov 20000 'warn)
        (check (floor-governor-rehydrate-aux! gov 'aux-r) => #f)
        ;; Under 'critical pressure, rehydrate MUST fail closed!
        (floor-governor-update-live-telemetry! gov 20000 'critical)
        (check (floor-governor-rehydrate-aux! gov 'aux-r) => #f)
        ;; Under 'nominal with tight live RAM (11000 - 1500 = 9500 < 10159), MUST fail closed!
        (floor-governor-update-live-telemetry! gov 11000 'nominal)
        (check (floor-governor-rehydrate-aux! gov 'aux-r) => #f)
        ;; Under 'nominal with ample live RAM (20000), rehydrate succeeds & debits 1500!
        (floor-governor-update-live-telemetry! gov 20000 'nominal)
        (check (floor-governor-rehydrate-aux! gov 'aux-r) => #t)
        (check (hash-get (floor-governor-snapshot gov) "live_avail_mib") => 18500)
        (floor-governor-close! gov)))

    (test-case "RT-18: Serving-plane MemoryGovernor binds MemoryFloorGovernor fail-closed (no split-brain)"
      (reset-memory-governor!)
      (configure-memory-governor! 5120 80 92 98 250)
      (let ((fg (make-memory-floor-governor 32768 SingleMachineFiveGigFloorPolicy.
                                            live-avail-mib: 20000)))
        (check (memory-governor-attach-floor-governor! fg) => #t)
        (check (memory-governor-admit-allowed?) => #t)
        ;; Floor governor transitions to 'critical while server governor level is still 0 (normal)
        (floor-governor-update-live-telemetry! fg 2000 'critical)
        (check (memory-governor-pressure-code) => 0)
        ;; Fail-closed conjunction MUST deny HTTP admission!
        (check (memory-governor-admit-allowed?) => #f)
        ;; Recovering floor governor re-enables admission
        (floor-governor-update-live-telemetry! fg 20000 'nominal)
        (check (memory-governor-admit-allowed?) => #t)
        (floor-governor-close! fg)
        (reset-memory-governor!)))

    (test-case "RT-19: Two-layer 2-bit superposition protects permanent noneOf & blocks cyclic resurrection"
      (let ((st (delc-jtms-store-create)))
        ;; Permanent refutation of 'unsafe-opt
        (check (delc-jtms-refute-none-of! st 'unsafe-opt #f) => +delc-sup-none-of+)
        ;; Ephemeral HYPOTHETICAL_FORK asserts 'unsafe-opt -> temporary conflict (3)
        (check (delc-jtms-assert-just! st 'unsafe-opt #t) => +delc-sup-conflict+)
        (check (delc-jtms-has-conflict? st) => #t)
        ;; Clearing ephemeral branches MUST preserve permanent noneOf (2) — NEVER wipe to 0!
        (delc-jtms-clear-ephemeral-branches! st)
        (check (delc-jtms-branch-state st 'unsafe-opt) => +delc-sup-none-of+)
        (check (delc-jtms-has-conflict? st) => #f)
        ;; Subsequent permanent assert on 'unsafe-opt MUST hit conflict (3)!
        (check (delc-jtms-assert-just! st 'unsafe-opt #f) => +delc-sup-conflict+)

        ;; RT-19b: Self-cyclic witness & refuted node resurrection MUST be blocked
        (delc-jtms-register-witness! st 'derived '(prem-a))
        (check (delc-jtms-node-supported? st 'derived) => #t)
        ;; Permanent noneOf on 'prem-a MUST propagate invalidation to 'derived
        (delc-jtms-refute-none-of! st 'prem-a #f)
        (check (delc-jtms-node-supported? st 'derived) => #f)
        ;; Self-cyclic witness cannot resurrect 'derived
        (delc-jtms-register-witness! st 'derived '(derived))
        (check (delc-jtms-node-supported? st 'derived) => #f)
        ;; Permanently refuted node cannot be resurrected even with an alive clause
        (delc-jtms-refute-none-of! st 'dead-refuted #f)
        (delc-jtms-register-witness! st 'dead-refuted '(alive-p))
        (check (delc-jtms-node-supported? st 'dead-refuted) => #f)))

    (test-case "RT-20: Atomic burn-lease + seen-MAC replay firewall + frame-epoch fence on 284B grafts"
      (let* ((master (make-u8vector 32 77))
             (tkey   (delc-kdf-derive-tenant-key master 42 10 999))
             (lease  (delc-lease-create 42 10 50 5))
             (hsp    (make-u8vector 32 11))
             (hdt    (make-u8vector 32 22))
             (toks   (u32vector 101 102 103 104))
             (pars   (u32vector 0 0 1 2))
             (frame  (delc-graft-pack-284b tkey 42 10 4 0 hsp 128 toks pars hdt))
             (bad-ep (delc-graft-pack-284b tkey 42 99 4 0 hsp 128 toks pars hdt))
             (bad-bn (delc-graft-pack-284b tkey 42 10 999 0 hsp 128 toks pars hdt)))
        (check (u8vector? frame) => #t)
        ;; First valid unpack succeeds (burn_spent: 0 -> 1)
        (let ((r1 (delc-graft-unpack-284b frame tkey lease 42 15 1)))
          (check (.@ r1 ok?) => #t)
          (check (delc-burn-lease-burn-spent lease) => 1))
        ;; Immediate replay of identical frame MUST fail with 'replay-detected and 0 burn change
        (let ((r2 (delc-graft-unpack-284b frame tkey lease 42 15 1)))
          (check (.@ r2 ok?) => #f)
          (check (.@ r2 reason) => 'replay-detected)
          (check (delc-burn-lease-burn-spent lease) => 1))
        ;; Mismatched lease-epoch header MUST fail with 'lease-epoch-mismatch
        (let ((r3 (delc-graft-unpack-284b bad-ep tkey lease 42 15 1)))
          (check (.@ r3 ok?) => #f)
          (check (.@ r3 reason) => 'lease-epoch-mismatch))
        ;; Overstated burn claim MUST fail with 'invalid-burn-claim
        (let ((r4 (delc-graft-unpack-284b bad-bn tkey lease 42 15 1)))
          (check (.@ r4 ok?) => #f)
          (check (.@ r4 reason) => 'invalid-burn-claim))
        ;; Concurrent 8-thread contention on burn-limit=5 (remaining 4) MUST admit exactly 4!
        (let* ((ok-box (box 0))
               (mu     (make-mutex 'cnt))
               (threads
                (let lp ((i 0) (acc '()))
                  (if (fx>= i 8)
                    acc
                    (lp (fx+ i 1)
                        (cons (spawn
                                (lambda ()
                                  (when (eq? (delc-lease-consume! lease 42 15 1) 'ok)
                                    (mutex-lock! mu)
                                    (set-box! ok-box (fx+ (unbox ok-box) 1))
                                    (mutex-unlock! mu))))
                              acc))))))
          (for-each thread-join! threads)
          (check (unbox ok-box) => 4)
          (check (delc-burn-lease-burn-spent lease) => 5))))

    (test-case "RT-21: Operator validation & per-(src,dst,sym) AST Def-Use bridge <8% enforcement"
      ;; Forged unstable / NaN / mismatched operators fail closed
      (let* ((id2   (delc-affine-identity "id" 2 2))
             (bad-r (make-delc-affine-operator "bad-rho" 2 2 1
                      (f64vector 1.0 0.0 0.0 1.0) (f64vector 0.0 0.0 0.0 0.0) 5.0))
             (bad-n (make-delc-affine-operator "bad-nan" 2 2 1
                      (f64vector +nan.0 0.0 0.0 1.0) (f64vector 0.0 0.0 0.0 0.0) 0.9))
             (bad-l (make-delc-affine-operator "bad-len" 2 2 1
                      (f64vector 1.0 0.0) (f64vector 0.0 0.0 0.0 0.0) 0.9)))
        (check (delc-affine-identity "zero" 0 2) => #f)
        (check (delc-affine-operator-valid? id2) => #t)
        (check (delc-affine-operator-valid? bad-r) => #f)
        (check (delc-affine-operator-valid? bad-n) => #f)
        (check (delc-affine-operator-valid? bad-l) => #f)
        (check (delc-affine-compose id2 bad-r) => #f)
        (check (delc-affine-compose id2 bad-n) => #f)
        (check (delc-affine-apply (f64vector 1.0 2.0) id2) => #f)
        (check (delc-affine-apply (f64vector +nan.0 0.0 0.0 0.0) id2) => #f))

      ;; Shared symbol across 3 distinct consumer blocks (4+4+4 = 12/100 = 12% >= 8%) MUST fail closed!
      (let* ((blks  '(("A" . 25) ("B" . 25) ("C" . 25) ("D" . 25)))
             (edges '(("A" "B" "shared_sym" 4)
                      ("A" "C" "shared_sym" 4)
                      ("A" "D" "shared_sym" 4)))
             (plan  (delc-plan-ast-defuse-bridge blks edges)))
        (check (delc-bridge-plan-bridge-tokens plan) => 12)
        (check (delc-bridge-plan-bridge-bps plan) => 1200)
        (check (delc-bridge-plan-admitted? plan) => #f)
        (check (delc-bridge-plan-mode plan) => 'full-recompute-fallback))

      ;; Phantom block reference MUST fail closed even when token count < 8%
      (let* ((blks  '(("A" . 50) ("B" . 50)))
             (edges '(("A" "PHANTOM" "sym1" 1)))
             (plan  (delc-plan-ast-defuse-bridge blks edges)))
        (check (delc-bridge-plan-admitted? plan) => #f)))))

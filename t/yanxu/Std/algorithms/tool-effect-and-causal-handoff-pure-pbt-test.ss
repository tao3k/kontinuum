;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Conformance Suite for `std/algorithms/tool-effect-and-causal-handoff.ss`.

(import :std/test
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff)

(export tool-effect-and-causal-handoff-pure-pbt-test)

(def tool-effect-and-causal-handoff-pure-pbt-test
  (test-suite "tool-effect-and-causal-handoff pure PBT & ghost/floor firewall"
    (test-case "ToolEffectLedger dry-run staging, idempotent outbox, crash resume & rewind floor"
      (let ((ledger (tool-effect-ledger-create)))
        (check (tool-effect-ledger? ledger) => #t)
        (check (tool-effect-ledger-safe? ledger) => #t)
        (check (tool-effect-ledger-epoch ledger) => 1)

        ;; Stage speculative tool #b0001 and abort -> zero committed mutations
        (tool-effect-ledger-stage! ledger #b0001 #f)
        (check (tool-effect-ledger-staged-mask ledger) => #b0001)
        (tool-effect-ledger-abort-staging! ledger)
        (check (tool-effect-ledger-staged-mask ledger) => 0)
        (check (tool-effect-ledger-committed-mask ledger) => 0)

        ;; Stale epoch and unverified commits fail closed and clear speculative staging
        (tool-effect-ledger-stage! ledger #b0001 #f)
        (check (tool-effect-ledger-commit-winner! ledger 0 #t 24) => #f)
        (check (tool-effect-ledger-staged-mask ledger) => 0)
        (tool-effect-ledger-stage! ledger #b0001 #f)
        (check (tool-effect-ledger-commit-winner! ledger 1 #f 24) => #f)
        (check (tool-effect-ledger-staged-mask ledger) => 0)
        ;; Stage compensable #b0001 + irreversible #b0010 and commit verified winner
        (tool-effect-ledger-stage! ledger #b0001 #f)
        (tool-effect-ledger-stage! ledger #b0010 #t)
        (check (tool-effect-ledger-commit-winner! ledger 1 #t 24) => #t)
        (check (tool-effect-ledger-committed-mask ledger) => #b0011)
        (check (tool-effect-ledger-irreversible-mask ledger) => #b0010)
        (check (tool-effect-ledger-irreversible-floor ledger) => 24)
        (check (tool-effect-ledger-current-watermark ledger) => 24)
        (check (tool-effect-ledger-commits-count ledger) => 1)

        ;; Crash drops volatile staging while preserving committed idempotence
        (tool-effect-ledger-stage! ledger #b0100 #f)
        (tool-effect-ledger-crash-resume! ledger)
        (check (tool-effect-ledger-staged-mask ledger) => 0)
        (check (tool-effect-ledger-crashes-recovered ledger) => 1)
        (check (tool-effect-ledger-retry-idempotent! ledger #b0001 #f 24) => #f)
        (check (tool-effect-ledger-blocked-replays ledger) => 3)
        (check (tool-effect-ledger-retry-idempotent! ledger #b0100 #f 28) => #t)
        (check (fxand (tool-effect-ledger-committed-mask ledger) #b0100) => #b0100)

        ;; Rewind below irreversible floor (24) or below SSE pos (30) or touching irreversible #b0010 fails closed
        (check (tool-effect-ledger-guarded-rewind-compensate! ledger 12 0 #b0001) => #f)
        (check (tool-effect-ledger-guarded-rewind-compensate! ledger 26 30 #b0001) => #f)
        (check (tool-effect-ledger-guarded-rewind-compensate! ledger 32 0 #b0010) => #f)
        (check (fx>= (tool-effect-ledger-blocked-floor-breaches ledger) 2) => #t)

        ;; Valid rewind at pos=32 compensates #b0001 and blocks zombie replay
        (check (tool-effect-ledger-guarded-rewind-compensate! ledger 32 0 #b0001) => #t)
        (check (tool-effect-ledger-compensated-mask ledger) => #b0001)
        (check (tool-effect-ledger-compensations-count ledger) => 1)
        (check (tool-effect-ledger-retry-idempotent! ledger #b0001 #f 40) => #f)
        (check (tool-effect-ledger-safe? ledger) => #t)))

    (test-case "CausalHandoffFirewall blocks ghost, compensated, unclosed-think, dirty & oversized handoffs"
      (let ((ledger (tool-effect-ledger-create))
            (fw     (causal-handoff-create 4 #b0011)))
        (check (causal-handoff? fw) => #t)
        (check (causal-handoff-safe? fw) => #t)
        (check (causal-handoff-max-slots fw) => 4)

        (tool-effect-ledger-stage! ledger #b0001 #f)
        (tool-effect-ledger-stage! ledger #b0010 #t)
        (tool-effect-ledger-commit-winner! ledger 1 #t 20)
        (tool-effect-ledger-guarded-rewind-compensate! ledger 30 0 #b0001)
        (tool-effect-ledger-stage! ledger #b0100 #f) ;; uncommitted ghost

        (let ((wep (causal-handoff-world-epoch fw)))
          ;; Compensated #b0001, uncommitted #b0100, unclosed think, unverified, oversized, stale epoch all rejected
          (check (causal-handoff-admit-fields! fw wep #b1000 #b0001 2 #t #t ledger) => #f)
          (check (causal-handoff-admit-fields! fw wep #b1000 #b0100 2 #t #t ledger) => #f)
          (check (causal-handoff-admit-fields! fw wep #b1000 #b0010 2 #t #f ledger) => #f)
          (check (causal-handoff-admit-fields! fw wep #b1000 #b0010 2 #f #t ledger) => #f)
          (check (causal-handoff-admit-fields! fw wep #b1000 #b0010 8 #t #t ledger) => #f)
          (check (causal-handoff-admit-fields! fw (fx- wep 1) #b1000 #b0010 2 #t #t ledger) => #f)
          (check (fx>= (causal-handoff-ghost-tool-blocked fw) 2) => #t)
          (check (fx>= (causal-handoff-unclosed-think-blocked fw) 1) => #t)

          ;; Valid emitted envelope carries live committed #b0010 and is admitted
          (let ((env (causal-handoff-emit-envelope fw ledger #b1000 3 #t #t)))
            (check (causal-handoff-envelope? env) => #t)
            (check (causal-handoff-envelope-tool-mask env) => #b0010)
            (check (causal-handoff-admit-envelope! fw env ledger) => #t)
            (check (causal-handoff-accepted-count fw) => 1)
            (check (causal-handoff-peak-payload-slots fw) => 3))

          ;; World shift marks #b0001 dirty, rejects dirty overlap, surgical reverify clears it
          (causal-handoff-world-shift! fw #b0001)
          (check (causal-handoff-world-epoch fw) => (fx+ wep 1))
          (check (causal-handoff-admit-fields! fw (causal-handoff-world-epoch fw) #b0001 #b0010 1 #t #t ledger) => #f)
          (causal-handoff-surgical-reverify! fw #b0001)
          (check (causal-handoff-dirty-mask fw) => 0)
          (check (causal-handoff-admit-fields! fw (causal-handoff-world-epoch fw) #b0001 #b0010 1 #t #t ledger) => #t)
          (check (causal-handoff-safe? fw) => #t))))))

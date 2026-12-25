;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Red-Team Tests for Constitutional Law 38
;;; (`HC-1a..1e` + `RED-NEG-HC-1..8`):
;;; `t/yanxu/Std/holographic-branch-corouting-closure-pbt-test.ss`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure)

(export holographic-branch-corouting-closure-pbt-test)

(def holographic-branch-corouting-closure-pbt-test
  (test-suite "Constitutional Law 38 (HC-1a..1e) Holographic Branch-KV & Zero-Thrash MoE PBT"
    (test-case "HC-1a: Branch KV key isolation (epoch, fold-mask, cert) + RED-NEG-HC-1/2/3"
      (let* ((k-ok   (make-hc-branch-kv-key 101 7 2 99))
             (k-ep1  (make-hc-branch-kv-key 101 7 1 99))
             (k-fld0 (make-hc-branch-kv-key 101 0 2 99))
             (k-crt  (make-hc-branch-kv-key 101 7 2 88)))
        (check (hc-branch-cache-lookup-admissible? k-ok k-ok 2 117) => #t)
        ;; RED-NEG-HC-1: stale corpus epoch MUST be rejected
        (check (hc-branch-cache-lookup-admissible? k-ep1 k-ok 2 117) => #f)
        (check (hc-branch-cache-lookup-admissible? k-ep1 k-ep1 2 117) => #f)
        ;; RED-NEG-HC-2: fold-mask mismatch MUST be rejected
        (check (hc-branch-cache-lookup-admissible? k-fld0 k-ok 2 117) => #f)
        ;; Certificate mismatch & empty tokLen MUST be rejected
        (check (hc-branch-cache-lookup-admissible? k-crt k-ok 2 117) => #f)
        (check (hc-branch-cache-lookup-admissible? k-ok k-ok 2 0) => #f)
        ;; RED-NEG-HC-3: UMA cache overflow violates invariant
        (check (hc-branch-cache-inv? 4 270 8 256 4 0) => #f)
        (check (hc-branch-cache-inv? 4 200 8 256 6 2) => #t)
        ;; LRU eviction planner strictly preserves UMA budget & branch count
        (let-values (((adm? evs rem-b)
                      (hc-branch-cache-plan-lru-evictions
                        '((a . 100) (b . 100) (c . 50)) 3 250 80 8 256)))
          (check adm? => #t)
          (check evs => '(a))
          (check (<= (+ rem-b 80) 256) => #t))
        ;; Single bundle exceeding total budget is rejected cleanly
        (let-values (((adm? _evs _rb)
                      (hc-branch-cache-plan-lru-evictions '((a . 100)) 1 100 300 8 256)))
          (check adm? => #f))))

    (test-case "HC-1b: Context-scoped Trace-JIT zero Turn-0 collision & W=16 unlock + RED-NEG-HC-4/5"
      (let ((k1 (make-hc-scoped-trace-key 1 4001 8001 99999))
            (k2 (make-hc-scoped-trace-key 1 4002 8002 99999)))
        (check (hc-scoped-trace-lookup-admissible? k1 k1 1) => #t)
        ;; RED-NEG-HC-4: cross-topic Turn-0 boilerplate collision MUST be rejected
        (check (hc-scoped-trace-lookup-admissible? k1 k2 1) => #f)
        ;; RED-NEG-HC-5: stale epoch MUST be rejected
        (check (hc-scoped-trace-lookup-admissible? k1 k1 2) => #f)
        ;; Distinct scopes produce distinct 60-bit mixes
        (check (= (hc-scoped-trace-mix-u64 1 4001 8001)
                  (hc-scoped-trace-mix-u64 1 4002 8002)) => #f)
        ;; MoE W=16 unlock on scoped hit or hot streak
        (check (hc-moe-wave-cap #t #t 32) => 16)
        (check (hc-moe-wave-cap #t #f 32) => 8)
        (check (hc-moe-wave-cap #t #t 10) => 10)
        (check (hc-moe-wave-cap #f #f 32) => 16)))

    (test-case "HC-1c: Zero-thrash rate-capped MoE promotion gate + RED-NEG-HC-6/7/8"
      ;; Free slot always fills without eviction
      (check (hc-decide-cold-expert-action #f 8 #t 0 0 1 1 0 6 0 0) => 'fill-free-slot)
      ;; Legitimate multi-wave persistent decode expert promotes within cap
      (check (hc-decide-cold-expert-action #f 8 #f 0 0 2 20 2 6 5 10) => 'promote-replace)
      ;; RED-NEG-HC-6: single-wave burst (distinct-decode-waves = 1) MUST bypass
      (check (hc-decide-cold-expert-action #f 8 #f 0 0 1 20 2 6 5 10) => 'stage-transient-bypass)
      ;; RED-NEG-HC-7: exhausted wave cap (4) or layer cap (1) MUST bypass
      (check (hc-decide-cold-expert-action #f 8 #f 0 4 5 40 2 6 5 10) => 'stage-transient-bypass)
      (check (hc-decide-cold-expert-action #f 8 #f 1 1 5 40 2 6 5 10) => 'stage-transient-bypass)
      ;; RED-NEG-HC-8: in-flight GPU victim (last-gpu-epoch > completed) MUST bypass
      (check (hc-decide-cold-expert-action #f 8 #f 0 0 5 40 2 6 11 10) => 'stage-transient-bypass)
      ;; Prefill or batch > 16 or insufficient dominance MUST bypass
      (check (hc-decide-cold-expert-action #t 8 #f 0 0 5 40 2 6 5 10) => 'stage-transient-bypass)
      (check (hc-decide-cold-expert-action #f 24 #f 0 0 5 40 2 6 5 10) => 'stage-transient-bypass)
      (check (hc-decide-cold-expert-action #f 8 #f 0 0 3 9 2 6 5 10) => 'stage-transient-bypass))

    (test-case "HC-1d: Affinity Top-K bound, 128t NR=1 row grid & POO policy"
      (check (hc-affinity-trim-topk '(3 7 3 -1 9 1 2 4 5 6 8 10 11)) => '(3 7 9 1 2 4 5 6))
      (check (hc-high-occ-row-grid-x 704) => 176)
      (check (hc-high-occ-row-grid-x 2816) => 704)
      (check (hc-high-occ-row-grid-x 705) => 177)
      (check (.@ HolographicBranchCoRoutingClosurePolicy. max-promotes-per-wave) => 4)
      (check (.@ HolographicBranchCoRoutingClosurePolicy. max-moe-wave-width) => 16))))

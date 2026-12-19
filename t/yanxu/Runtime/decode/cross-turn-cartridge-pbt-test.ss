;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for ADR-0120 Cross-Turn State Cartridge Manager
;;; & Multi-Turn Epistemic Chat Session (`cross-turn-cartridge-pbt-test.ss`).
;;;
;;; Pure Scheme (zero GPU hardware required, zero `Any`, zero raw mutex).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session)

(export cross-turn-cartridge-pbt-test)

(def (%mk-seq len (seed 1))
  (let ((v (make-s32vector len 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i len) v)
      (s32vector-set! v i (fx+ 10 (fxmodulo (fx+ (fx* i 31) seed) 5000))))))

(def (%concat-s32 a b)
  (let* ((na (s32vector-length a))
         (nb (s32vector-length b))
         (v  (make-s32vector (fx+ na nb) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i na)) (s32vector-set! v i (s32vector-ref a i)))
    (do ((i 0 (fx+ i 1))) ((fx>= i nb)) (s32vector-set! v (fx+ na i) (s32vector-ref b i)))
    v))

(def cross-turn-cartridge-pbt-test
  (test-suite "ADR-0120 cross-turn algebraic state cartridge & chat session pbt"

    (test-case "1. Monotonic multi-turn continuation achieves O(blast_radius) zero-re-prefill"
      (let* ((mgr (create-cross-turn-cartridge-manager #f slot-cap: 4 swa-slack-override: 0))
             (t1  (%mk-seq 4096 7))
             (p1  (cross-turn-plan-prefill mgr t1 4095)))
        ;; Turn 1: cold prefill
        (check (cross-turn-prefill-plan-action p1) => 'cold-prefill)
        (check (cross-turn-prefill-plan-delta-tokens p1) => 4095)
        (cross-turn-record-committed-span! mgr t1 0 4095)
        (cross-turn-capture-checkpoint! mgr (s32vector-ref t1 4095))
        (cross-turn-record-prefill-stats! mgr p1)
        ;; Simulate 64 decoded tokens appended after seed token
        (let* ((ans (%mk-seq 64 99))
               (t1-full (%concat-s32 t1 ans)))
          (cross-turn-record-committed-span! mgr t1 4095 1)
          (cross-turn-record-committed-span! mgr ans 0 63)
          ;; Turn 2: appends 120 user tokens -> live-continue skips ALL 4159 prefix tokens!
          (let* ((u2  (%mk-seq 120 201))
                 (t2  (%concat-s32 t1-full u2))
                 (p2  (cross-turn-plan-prefill mgr t2 (fx- (s32vector-length t2) 1))))
            (check (cross-turn-prefill-plan-action p2) => 'live-continue)
            (check (cross-turn-prefill-plan-start-pos p2) => 4159)
            (check (cross-turn-prefill-plan-reused-tokens p2) => 4159)
            (check (cross-turn-prefill-plan-delta-tokens p2) => 120)
            (cross-turn-record-prefill-stats! mgr p2)
            (let ((st (cross-turn-cartridge-stats mgr)))
              (check (cdr (assq 'live-continue-hits st)) => 1)
              (check (cdr (assq 'reused-prefix-toks st)) => 4159))))))

    (test-case "2. Mid-session branch/edit triggers cartridge-restore to deepest valid checkpoint"
      (let* ((mgr  (create-cross-turn-cartridge-manager #f slot-cap: 4 swa-slack-override: 0))
             (sys  (%mk-seq 2048 11))
             (tr1  (%mk-seq 256 22))
             (tr2a (%mk-seq 128 33))
             (tr2b (%mk-seq 96 44)))
        ;; Turn 1: sys + tr1 (checkpoint at 2048 AND at 2304)
        (cross-turn-record-committed-span! mgr sys 0 2048)
        (let ((ck-sys (cross-turn-capture-checkpoint! mgr 0)))
          (check (cartridge-checkpoint? ck-sys) => #t)
          (cross-turn-record-committed-span! mgr tr1 0 256)
          (let ((ck-t1 (cross-turn-capture-checkpoint! mgr 0)))
            (check (cartridge-checkpoint? ck-t1) => #t)
            (cross-turn-record-committed-span! mgr tr2a 0 128)
            ;; Branch edit: keeps sys + tr1, replaces tr2a with tr2b -> restores ck-t1!
            (let* ((branch (%concat-s32 (%concat-s32 sys tr1) tr2b))
                   (plan   (cross-turn-plan-prefill mgr branch (s32vector-length branch))))
              (check (cross-turn-prefill-plan-action plan) => 'cartridge-restore)
              (check (cross-turn-prefill-plan-start-pos plan) => 2304)
              (check (cross-turn-prefill-plan-delta-tokens plan) => 96)
              (check (cross-turn-restore-checkpoint! mgr (cross-turn-prefill-plan-checkpoint plan)) => #t)
              (check (cross-turn-cartridge-manager-live-len mgr) => 2304))))))

    (test-case "3. Fail-closed circular SWA ring anti-aliasing guard blocks overwritten checkpoints"
      (let* ((mgr (create-cross-turn-cartridge-manager #f slot-cap: 4 swa-slack-override: 512))
             (p0  (%mk-seq 200 1))
             (p1  (%mk-seq 600 2))
             (alt (%mk-seq 80 3)))
        ;; Checkpoint at pos=200
        (cross-turn-record-committed-span! mgr p0 0 200)
        (check (cartridge-checkpoint? (cross-turn-capture-checkpoint! mgr 0)) => #t)
        ;; Advance by 600 >= swa-slack (512) -> SWA ring wrapped and overwrote pos=200!
        (cross-turn-record-committed-span! mgr p1 0 600)
        (let* ((branch (%concat-s32 p0 alt))
               (plan   (cross-turn-plan-prefill mgr branch (s32vector-length branch))))
          ;; MUST fail-closed to cold-prefill instead of reading aliased SWA KV!
          (check (cross-turn-prefill-plan-action plan) => 'cold-prefill)
          (check (cdr (assq 'swa-guard-blocks (cross-turn-cartridge-stats mgr))) => 1))))

    (test-case "4. 100-trial randomized PBT: prefix match, Merkle integrity, and LRU slot cap hold"
      (let ((mgr  (create-cross-turn-cartridge-manager #f slot-cap: 3 swa-slack-override: 0))
            (base (%mk-seq 512 5)))
        (cross-turn-record-committed-span! mgr base 0 512)
        (cross-turn-capture-checkpoint! mgr 0)
        (do ((trial 0 (fx+ trial 1))) ((fx>= trial 100))
          (let* ((keep-k (if (fx= (fxmodulo trial 3) 0) 512 (fxmodulo (fx* trial 37) 513)))
                 (ext    (%mk-seq (fx+ 16 (fxmodulo trial 48)) (fx+ 100 trial)))
                 (pfx    (make-s32vector keep-k 0)))
            (do ((i 0 (fx+ i 1))) ((fx>= i keep-k)) (s32vector-set! pfx i (s32vector-ref base i)))
            (let* ((cand (%concat-s32 pfx ext))
                   (n    (s32vector-length cand))
                   (plan (cross-turn-plan-prefill mgr cand n))
                   (st   (cross-turn-prefill-plan-start-pos plan))
                   (del  (cross-turn-prefill-plan-delta-tokens plan)))
              (check (fx+ st del) => n)
              (check (fx<= (length (cross-turn-cartridge-manager-checkpoints mgr)) 3) => #t)
              (when (eq? (cross-turn-prefill-plan-action plan) 'cartridge-restore)
                (let ((ck (cross-turn-prefill-plan-checkpoint plan)))
                  (check (s32-lcp-len (cartridge-checkpoint-prefix-toks ck) st cand n) => st)
                  (check (= (fnv64-s32-prefix cand st) (cartridge-checkpoint-merkle-digest ck)) => #t))))))))

    (test-case "5. POO descriptors expose exact zero-ULP identities"
      (check (.@ CrossTurnCartridgeManager. zero-ulp-exact?) => #t)
      (check (.@ CrossTurnCartridgeManager. feature-name) => 'decode-cross-turn-algebraic-state-cartridge)
      (check (.@ EpistemicChatSession. zero-ulp-exact?) => #t)
      (check (.@ EpistemicChatSession. feature-name) => 'decode-epistemic-multiturn-chat-session))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Yuanxu PBT for Bidirectional Cross-Family Template-Whitespace Alignment
;;; (`BFL-1`), Periodic `Bucket-3` Split-Merkle Cut-Set Cadence (`BFL-2`),
;;; Fail-Closed Bounded `HostUmaCrossProcessGuard.` Lease Backoff (`BFL-3`),
;;; and Live HTTP Federation Boot Preflight (`BFL-4`).

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.))

(export bidirectional-template-align-and-cadence-pbt-test)

(def bidirectional-template-align-and-cadence-pbt-test
  (test-suite "Bidirectional Template Alignment, Bucket-3 Cadence, and Bounded UMA Backoff PBT"

    (test-case "BFL-1: Bounded pure-whitespace template alignment certifies Qwen3.5 leading newline and rejects semantic spoofs"
      ;; Pure whitespace classifier checks
      (check (qsm.token-text-pure-whitespace? "\n") => #t)
      (check (qsm.token-text-pure-whitespace? " \t\r\n") => #t)
      (check (qsm.token-text-pure-whitespace? "") => #f)
      (check (qsm.token-text-pure-whitespace? "not ") => #f)
      (check (qsm.token-text-pure-whitespace? " 3") => #f)

      ;; Case A: Receiver emits Qwen3.5 ChatML leading `"\n"` (tok=198, +1100 milli) before `"391"` `(18 24 16)`
      (let ((pos 0)
            (adv-toks '()))
        (let-values (((res pfx-cnt)
                      (qsm.gpu-prog-verify-cross-vocab-sequence-aligned!
                        '(18 24 16)
                        (lambda (_pfx-idx)
                          (if (fx= pos 0)
                            (values #t 198 "\n" 1100)
                            (values #t 18 "3" 5400)))
                        (lambda (_pfx-idx tok)
                          (set! adv-toks (cons tok adv-toks))
                          (set! pos (fx+ pos 1))
                          #t)
                        (lambda (idx tok)
                          ;; After aligning tok=198 (`pos = 1`), verify `(18 24 16)` at strict positive margin
                          (if (and (fx= pos 1) (fx= tok (list-ref '(18 24 16) idx)))
                            (values #t 5200 1)
                            (values #t -9000 1)))
                        eps-hw-milli: 15)))
          (check pfx-cnt => 1)
          (check adv-toks => '(198))
          (check (qsm.cross-vocab-seq-verify-result-verdict-sym res) => 'mount-zero-gpu)
          (check (qsm.cross-vocab-seq-verify-result-min-margin-milli res) => 5200)
          (check (qsm.cross-vocab-seq-verify-result-tokens-checked res) => 3)))

      ;; Case B: Adversarial semantic prefix `"not "` MUST NOT be skipped -> immediately slashed!
      (let ((adv-calls 0))
        (let-values (((res pfx-cnt)
                      (qsm.gpu-prog-verify-cross-vocab-sequence-aligned!
                        '(18 24 16)
                        (lambda (_pfx-idx) (values #t 777 "not " 8000))
                        (lambda (_pfx-idx _tok) (set! adv-calls (fx+ adv-calls 1)) #t)
                        (lambda (_idx _tok) (values #t -6500 1))
                        eps-hw-milli: 15)))
          (check pfx-cnt => 0)
          (check adv-calls => 0)
          (check (qsm.cross-vocab-seq-verify-result-verdict-sym res) => 'slash-byzantine)
          (check (qsm.cross-vocab-seq-verify-result-short-circuited? res) => #t)
          (check (qsm.cross-vocab-seq-verify-result-waves-saved res) => 2)))

      ;; Case C: Strictly bounded by cap = 2 even if caller requests max-prefix-cap = 10
      (let ((adv-calls 0))
        (let-values (((res pfx-cnt)
                      (qsm.gpu-prog-verify-cross-vocab-sequence-aligned!
                        '(18 24 16)
                        (lambda (_pfx-idx) (values #t 198 "\n" 4000))
                        (lambda (_pfx-idx _tok) (set! adv-calls (fx+ adv-calls 1)) #t)
                        (lambda (_idx _tok) (values #t -4000 1))
                        eps-hw-milli: 15
                        max-prefix-cap: 10)))
          (check pfx-cnt => 2)
          (check adv-calls => 2)
          (check (qsm.cross-vocab-seq-verify-result-verdict-sym res) => 'slash-byzantine))))

    (test-case "BFL-2: Periodic Bucket-3 cadence strictly enforces tail < 16 and rejects cut >= tail"
      ;; Fail-closed construction on unsafe intervals
      (check-exception (efed.create-bucket3-cadence-controller cut-interval: 16 tail-limit: 16) true)
      (check-exception (efed.create-bucket3-cadence-controller cut-interval: 0 tail-limit: 16) true)

      ;; Valid cut_interval = 8, tail_limit = 16: simulate 25 tokens with cut emission on trigger
      (let ((ctrl (efed.create-bucket3-cadence-controller cut-interval: 8 tail-limit: 16))
            (emits 0))
        (do ((t 0 (fx+ t 1))) ((fx>= t 25))
          (let ((act (efed.bucket3-cadence-record-token! ctrl 4096)))
            (if (eq? act 'emit-cutset)
              (begin
                (set! emits (fx+ emits 1))
                (efed.bucket3-cadence-mark-cut-emitted! ctrl))
              (begin
                ;; Whenever continue-decode, live uncheckpointed tail strictly < 8 < 16!
                (let* ((st (efed.bucket3-cadence-stats ctrl))
                       (ts (cdr (assq 'tokens-since-cut st))))
                  (check (fx< ts 8) => #t)
                  (check (fx> (qsm.bucket3-failover-replay-plan #t #t #t 32 (fx+ 32 ts) 2 2 16) 0) => #t))))))
        (check emits => 3)
        (let ((st (efed.bucket3-cadence-stats ctrl)))
          (check (cdr (assq 'cuts-emitted st)) => 3)
          (check (cdr (assq 'tokens-since-cut st)) => 1)
          (check (fx<= (cdr (assq 'max-tail-observed st)) 8) => #t))))

    (test-case "BFL-3: Fail-closed bounded UMA backoff absorbs transient Metal reclaim and halts on static impossibility"
      ;; 1) Transient contention clears on attempt 3 -> succeeds with exponential waits [250, 500]
      (let ((calls 0)
            (waits '()))
        (let-values (((ok? hdl atts tot-ms)
                      (efed.epistemic-bucket3-acquire-lease-with-backoff!
                        "/dev/null" 2048
                        max-attempts: 6
                        base-backoff-ms: 250
                        cap-backoff-ms: 1000
                        acquire-fn: (lambda ()
                                      (set! calls (fx+ calls 1))
                                      (if (fx< calls 3)
                                        (error "host-uma-acquire-model-lease!: fail-closed" 'live-host-avail-below-anti-swap-margin)
                                        'lease-ok-token))
                        wait-fn: (lambda (ms) (set! waits (append waits (list ms)))))))
          (check ok? => #t)
          (check hdl => 'lease-ok-token)
          (check atts => 3)
          (check waits => '(250 500))
          (check tot-ms => 750)))

      ;; 2) Static impossibility (`reject-model-exceeds-host-uma-cap`) fails closed IMMEDIATELY (1 attempt, 0 waits!)
      (let ((waits '()))
        (let-values (((ok? _err atts tot-ms)
                      (efed.epistemic-bucket3-acquire-lease-with-backoff!
                        "/dev/null" 2048
                        max-attempts: 8
                        base-backoff-ms: 250
                        cap-backoff-ms: 2000
                        acquire-fn: (lambda ()
                                      (error "host-uma-acquire-model-lease!: fail-closed" 'reject-model-exceeds-host-uma-cap))
                        wait-fn: (lambda (ms) (set! waits (cons ms waits))))))
          (check ok? => #f)
          (check atts => 1)
          (check waits => '())
          (check tot-ms => 0)))

      ;; 3) Persistent transient contention terminates at max-attempts with waits strictly <= cap-ms
      (let ((waits '()))
        (let-values (((ok? _err atts tot-ms)
                      (efed.epistemic-bucket3-acquire-lease-with-backoff!
                        "/dev/null" 2048
                        max-attempts: 5
                        base-backoff-ms: 200
                        cap-backoff-ms: 600
                        acquire-fn: (lambda ()
                                      (error "host-uma-acquire-model-lease!: fail-closed" 'transient-uma-contention))
                        wait-fn: (lambda (ms) (set! waits (append waits (list ms)))))))
          (check ok? => #f)
          (check atts => 5)
          (check waits => '(200 400 600 600))
          (check tot-ms => 1800))))

    (test-case "BFL-4: Live federation boot preflight admits disabled zero-overhead and rejects unsafe configs"
      (check (qsm.live-federation-boot-admitted #f 16 16 999 99) => 1)
      (check (qsm.live-federation-boot-admitted #t 8 16 15 8) => 2)
      (check (qsm.live-federation-boot-admitted #t 16 16 15 8) => 0)
      (check (qsm.live-federation-boot-admitted #t 8 16 0 8) => 0)
      (check (qsm.live-federation-boot-admitted #t 8 16 15 0) => 0))))

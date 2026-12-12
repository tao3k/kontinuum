;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration Test Suite for ADR-0156:
;;;   Durable Checkpoint Full De-C, Minimal-POSIX Syscall Slimming &
;;;   Native Certified Delimited-Continuation Distributed EMMU Effect Orchestration.

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/certified-orchestrator/orchestrator)

(export emmu-certified-continuation-orchestrator-test)

(def emmu-certified-continuation-orchestrator-test
  (test-suite "ADR-0156 Durable De-C, Minimal-POSIX Leaves & Certified Delimited Continuations"

    (test-case "Compile-time certified-effects-manifest classifies tail, fast-abort, and full"
      (let ((mt (emmu-certified-tail-manifest))
            (ma (emmu-certified-failover-guard-manifest))
            (mf (emmu-certified-migration-manifest)))
        (check (cdr (assq 'dispatch-kind mt)) => 'tail)
        (check (cdr (assq 'modes mt))
               => '((bloom-probe . tail-resumptive)
                    (affinity-score . tail-resumptive)
                    (checkpoint-seal . tail-resumptive)))
        (check (cdr (assq 'dispatch-kind ma)) => 'fast-abort)
        (check (cdr (assq 'modes ma))
               => '((quorum-check . tail-resumptive)
                    (reconcile-check . tail-resumptive)
                    (fail-closed . abort-only)))
        (check (cdr (assq 'dispatch-kind mf)) => 'full)
        (check (string? (cdr (assq 'digest mt))) => #t)))

    (test-case "Zero-capture 'tail certified routing composes Bloom + Affinity + stdlib SHA-256"
      (let* ((b0   (emmu-bloom-insert-prefix (emmu-bloom-empty-hex) #x12345678 #x9abcdef0))
             (gdig (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
             (r1   (run-emmu-certified-tail-routing
                     42 "sess-tail-1" b0 #x12345678 #x9abcdef0
                     12 16 4096 1024 2 8 gdig 1 1024 256 256))
             (r0   (run-emmu-certified-tail-routing
                     0 "sess-tail-0" b0 #x12345678 #x9abcdef0
                     12 16 4096 1024 2 8 gdig 1 1024 256 256)))
        (check (cdr (assq 'dispatch-kind r1)) => 'tail)
        (check (cdr (assq 'bloom-hit? r1)) => #t)
        (check (cdr (assq 'affinity-admitted? r1)) => #t)
        (check (cdr (assq 'affinity-http r1)) => 200)
        (check (> (cdr (assq 'affinity-score-bps r1)) 0) => #t)
        (check (cdr (assq 'seal-ok? r1)) => #t)
        (check (string-length (cdr (assq 'seal-sha256 r1))) => 64)
        (check (cdr (assq 'affinity-admitted? r0)) => #f)
        (check (cdr (assq 'affinity-http r0)) => 403)
        (check (cdr (assq 'seal-ok? r0)) => #f)))

    (test-case "Zero-capture 'fast-abort fail-closed guard aborts on tenant-0 and quorum reject"
      (let ((ok-r  (run-emmu-certified-failover-guard
                     42 5 3 0 1 2 999 30000 3 5 2 2 4 2 #t))
            (t0-r  (run-emmu-certified-failover-guard
                     0 5 3 0 1 2 999 30000 3 5 2 2 4 2 #t))
            (nq-r  (run-emmu-certified-failover-guard
                     42 5 2 0 1 2 999 30000 3 5 2 2 4 2 #t)))
        (check (cdr (assq 'admitted? ok-r)) => #t)
        (check (cdr (assq 'aborted? ok-r)) => #f)
        (check (cdr (assq 'http-status ok-r)) => 200)
        (check (cdr (assq 'quorum-term ok-r)) => 3)
        (check (cdr (assq 'admitted? t0-r)) => #f)
        (check (cdr (assq 'aborted? t0-r)) => #t)
        (check (cdr (assq 'http-status t0-r)) => 403)
        (check (cdr (assq 'admitted? nq-r)) => #f)
        (check (cdr (assq 'aborted? nq-r)) => #t)
        (check (cdr (assq 'http-status nq-r)) => 503)))

    (test-case "with-certified-frame proves opaque-top? = #f, epoch-gated migration, fork & ABA invalidation"
      (let* ((gdig (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
             (s1   (start-emmu-certified-evacuation-migration
                     42 "sess-mig-1" gdig 5 1024 512 256 cont-epoch: 7))
             (desc (CertifiedEvacuationSession-descriptor s1)))
        ;; Pure Gerbil-Scheme EMMU frame is 100% transparent (ZERO FFI auto-widening!).
        (check (emmu-certified-evacuation-transparent? s1) => #t)
        (check (frame-demand-descriptor-opaque-top? desc) => #f)
        (check (and (member "EMMU-PREFIX-BLOOM" (frame-demand-descriptor-read-set desc))
                    (member "EMMU-QUORUM-TERM" (frame-demand-descriptor-read-set desc)) #t)
               => #t)
        (check (frame-demand-pmin desc '("EMMU-PREFIX-BLOOM")) => 1)
        (check (frame-demand-pmin desc '("EMMU-QUORUM-TERM")) => 2)
        (check (emmu-certified-evacuation-migration-admitted? s1 schema-epoch: 1) => #t)
        (check (emmu-certified-evacuation-migration-admitted? s1 schema-epoch: 2) => #f)
        ;; Speculative shadow fork evaluates secondary peer without consuming primary!
        (let-values (((fok? fcode fres) (fork-emmu-certified-evacuation-shadow! s1 "peer-shadow-b")))
          (check fok? => #t)
          (check fcode => 200)
          (check (cdr (assq 'migrated? fres)) => #t)
          (check (cdr (assq 'target-peer fres)) => "peer-shadow-b")
          (check (cdr (assq 'epoch-gen fres)) => 6)
          (check (string-length (cdr (assq 'seal-sha256 fres))) => 64))
        ;; Epoch-skew migration is rejected fail-closed 409 before consuming primary.
        (let-values (((bok? bcode _br) (resume-emmu-certified-evacuation-migration! s1 "peer-a" schema-epoch: 99)))
          (check bok? => #f)
          (check bcode => 409))
        ;; Primary resume succeeds once and seals checkpoint with epoch_gen + 1.
        (let-values (((rok? rcode rres) (resume-emmu-certified-evacuation-migration! s1 "peer-primary-a")))
          (check rok? => #t)
          (check rcode => 200)
          (check (cdr (assq 'migrated? rres)) => #t)
          (check (cdr (assq 'target-peer rres)) => "peer-primary-a")
          (check (cdr (assq 'epoch-gen rres)) => 6))
        ;; Double resume fails closed 409 (linear one-shot safety).
        (let-values (((dok? dcode _dr) (resume-emmu-certified-evacuation-migration! s1 "peer-dup")))
          (check dok? => #f)
          (check dcode => 409)))
      ;; ABA-free async invalidation (`dirty = 1`) rejects stale resume fail-closed 409.
      (let* ((gdig (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
             (s2   (start-emmu-certified-evacuation-migration
                     42 "sess-mig-stale" gdig 3 1024 256 256 cont-epoch: 9)))
        (invalidate-emmu-certified-evacuation! s2)
        (let-values (((ok? code _res) (resume-emmu-certified-evacuation-migration! s2 "peer-late")))
          (check ok? => #f)
          (check code => 409))))

    (test-case "Deleted zero-syscall C/FFI files absent & 8-thread Actor-Fanout stress passes"
      (check (file-exists? "csrc/include/kont_emmu_durable_streaming_checkpoint.h") => #f)
      (check (file-exists? "csrc/core/substrate_durable_streaming_checkpoint.c") => #f)
      (check (file-exists? "csrc/ffi-durable-streaming-checkpoint.ss") => #f)
      (check (durable-streaming-checkpoint-caps) => 31)
      (check (graceful-drain-checkpoint-caps) => 31)
      (check (observability-quota-drain-caps) => 31)
      (check (audit-chain-policy-reload-caps) => 31)
      (let* ((gdig (compute-dsc-geometry-digest 16 128 512 256 256 32768 4))
             (b0   (emmu-bloom-insert-prefix (emmu-bloom-empty-hex) #xabcdef01 #x23456789))
             (threads
              (let lp ((i 0) (acc '()))
                (if (= i 8)
                  acc
                  (lp (+ i 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let lp2 ((j 0))
                              (when (< j 30)
                                (let ((r (run-emmu-certified-tail-routing
                                           (+ i 1) (string-append "fanout-" (number->string i) "-" (number->string j))
                                           b0 #xabcdef01 #x23456789 8 16 4096 1024 1 8 gdig (+ j 1) 1024 256 256)))
                                  (unless (and (cdr (assq 'bloom-hit? r))
                                               (cdr (assq 'seal-ok? r)))
                                    (error "fanout-tail-routing-failed")))
                                (let* ((s (start-emmu-certified-evacuation-migration
                                            (+ i 1) (string-append "mig-" (number->string i) "-" (number->string j))
                                            gdig (+ j 1) 1024 256 256 cont-epoch: (+ j 1))))
                                  (unless (emmu-certified-evacuation-transparent? s)
                                    (error "fanout-frame-opaque"))
                                  (let-values (((ok? _c _res)
                                                (resume-emmu-certified-evacuation-migration! s "peer-fanout")))
                                    (unless ok?
                                      (error "fanout-resume-failed"))))
                                (lp2 (+ j 1))))
                            'ok))
                        acc))))))
        (for-each (lambda (th) (check (thread-join! th) => 'ok)) threads)))))

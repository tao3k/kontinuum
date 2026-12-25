;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for
;;; `runtime/continuation/features/dual-slot-pipeline/pipeline.ss`
;;; (bound to `dev/proofs/lean/DualSlotAsyncPipelineSafety.lean`).

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/types)

(export dual-slot-async-pipeline-pure-pbt-test)

(def dual-slot-async-pipeline-pure-pbt-test
  (test-suite "dual-slot-async-pipeline pure PBT"
    (test-case "packed atomic word bijection across states, slots, and epochs"
      (for-each
        (lambda (st)
          (for-each
            (lambda (sl)
              (for-each
                (lambda (ep)
                  (let ((w (pipe-pack-word st sl ep)))
                    (check (pipe-word-state w) => st)
                    (check (pipe-word-slot w) => sl)
                    (check (pipe-word-epoch w) => ep)))
                '(0 1 7 42 1025)))
            '(0 1)))
        (list +SLOT-IDLE+ +SLOT-PREP+ +SLOT-READY+ +SLOT-GPU-EXEC+ +SLOT-RETIRE+))
      ;; Bit-masking guarantees out-of-range low bits do not corrupt slot/state
      (let ((w (pipe-pack-word 7 3 9)))
        (check (pipe-word-state w) => 7)
        (check (pipe-word-slot w) => 1)
        (check (pipe-word-epoch w) => 9)))

    (test-case "lock-free begin/exec/retire/abort/close and single-GPU mutual exclusion"
      (let ((p (create-dual-slot-pipeline)))
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
        (check (dual-slot-pipeline-slot-state p 1) => +SLOT-IDLE+)
        (check (dual-slot-pipeline-gpu-owner p) => -1)
        (check (dual-slot-pipeline-epoch p) => 0)
        (check (dual-slot-pipeline-closed? p) => #f)
        ;; Exec on IDLE slot fails and MUST release claimed GPU owner
        (check (dual-slot-exec! p 0 #f) => #f)
        (check (dual-slot-pipeline-gpu-owner p) => -1)
        ;; Prepare both disjoint slots
        (check (dual-slot-begin! p 0) => #t)
        (check (dual-slot-begin! p 0) => #f)
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-READY+)
        (check (dual-slot-begin! p 1) => #t)
        (check (dual-slot-pipeline-slot-state p 1) => +SLOT-READY+)
        ;; Exclusive GPU claim on slot 0 succeeds
        (check (dual-slot-exec! p 0 #f) => #t)
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-GPU-EXEC+)
        (check (dual-slot-pipeline-gpu-owner p) => 0)
        ;; Exclusive GPU claim on slot 1 MUST FAIL while slot 0 owns GPU (Lean Thm 3)
        (check (dual-slot-exec! p 1 #f) => #f)
        (check (dual-slot-pipeline-slot-state p 1) => +SLOT-READY+)
        ;; Same-slot overlapped exec on slot 0 MUST FAIL
        (check (dual-slot-exec! p 0 #t) => #f)
        ;; Disjoint peer-slot overlapped exec on slot 1 succeeds when overlapped? = #t
        (check (dual-slot-exec! p 1 #t) => #t)
        (check (dual-slot-pipeline-slot-state p 1) => +SLOT-GPU-EXEC+)
        ;; Retire both slots cleanly back to IDLE
        (let ((tel-before (dual-slot-pipeline-telemetry)))
          (check (dual-slot-retire! p 0) => #t)
          (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
          (check (dual-slot-pipeline-gpu-owner p) => -1)
          (check (dual-slot-retire! p 1) => #t)
          (check (dual-slot-pipeline-slot-state p 1) => +SLOT-IDLE+)
          (let ((tel-after (dual-slot-pipeline-telemetry)))
            (check (fx>= (hash-get tel-after "waves_completed")
                         (fx+ (hash-get tel-before "waves_completed") 2))
                   => #t)
            (check (hash-get tel-after "hot_path_wired") => #t)))
        ;; Retire on non-GPU_EXEC slot returns #f and force-resets + bumps epoch
        (let ((ep0 (dual-slot-pipeline-epoch p)))
          (check (dual-slot-begin! p 0) => #t)
          (check (dual-slot-retire! p 0) => #f)
          (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
          (check (fx> (dual-slot-pipeline-epoch p) ep0) => #t))
        ;; Abort on IDLE is a no-op; abort on non-IDLE resets to IDLE and bumps epoch
        (let ((ep1 (dual-slot-pipeline-epoch p)))
          (dual-slot-abort! p 0)
          (check (dual-slot-pipeline-epoch p) => ep1)
          (check (dual-slot-begin! p 0) => #t)
          (let ((ep2 (dual-slot-pipeline-epoch p)))
            (dual-slot-abort! p 0)
            (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
            (check (fx> (dual-slot-pipeline-epoch p) ep2) => #t)))
        ;; Close is idempotent (#t then #f) and gates begin!/exec!
        (check (dual-slot-pipeline-close! p) => #t)
        (check (dual-slot-pipeline-close! p) => #f)
        (check (dual-slot-pipeline-closed? p) => #t)
        (check (dual-slot-begin! p 0) => #f)
        (check (dual-slot-exec! p 0 #f) => #f)))

    (test-case "supervised Lane-A/Lane-B overlapped wave execution, iface, and default lifecycle"
      (reset-dual-slot-pipeline-fault-count!)
      (check (dual-slot-pipeline-fault-count) => 0)
      (let* ((p (start-dual-slot-actors! (create-dual-slot-pipeline)))
             (prep-fn   (lambda (s idx) (list 'prep s idx)))
             (gpu-fn    (lambda (s payload) (list 'gpu s payload)))
             (retire-fn (lambda (s out) (list 'done s out))))
        (check (dual-slot-run-overlapped-waves! p 0 prep-fn gpu-fn retire-fn) => '())
        (let ((r1 (dual-slot-run-overlapped-waves! p 1 prep-fn gpu-fn retire-fn)))
          (check (length r1) => 1)
          (check (car r1) => '(done 0 (gpu 0 (prep 0 0)))))
        (let ((r4 (dual-slot-run-overlapped-waves! p 4 prep-fn gpu-fn retire-fn)))
          (check (length r4) => 4)
          (check (map cadr r4) => '(0 1 0 1))
          (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
          (check (dual-slot-pipeline-slot-state p 1) => +SLOT-IDLE+)
          (check (dual-slot-pipeline-gpu-owner p) => -1))
        ;; Deterministic pair-gather barrier check: gpu(0) finishes first and signals
        ;; prep(1), which then fails with "prep1-barrier-err". Pair barrier MUST wait
        ;; for BOTH replies so `ds-unwrap-reply! prep-r` surfaces "prep1-barrier-err"
        ;; immediately (instead of returning early with `#f` and failing later on k=1).
        (let* ((c-gpu0 (make-completion 'pbt-gpu0-done))
               (caught-msg
                (with-catch
                  (lambda (e) (if (error? e) (error-message e) "non-error"))
                  (lambda ()
                    (dual-slot-run-overlapped-waves!
                      p 2
                      (lambda (s idx)
                        (when (fx= idx 1)
                          (completion-wait! c-gpu0)
                          (let spin ((n 5000))
                            (when (fx> n 0) (spin (fx- n 1))))
                          (error "prep1-barrier-err"))
                        (list 'prep s idx))
                      (lambda (s payload)
                        (when (equal? payload '(prep 0 0))
                          (completion-try-post! c-gpu0 #t))
                        (list 'gpu s payload))
                      retire-fn)
                    "no-error"))))
          (check caught-msg => "prep1-barrier-err")
          ;; Drain slot 0 (which finished gpu-exec into RETIRE) back to IDLE cleanly
          (dual-slot-abort! p 0)
          (dual-slot-abort! p 1)
          (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
          (check (dual-slot-pipeline-slot-state p 1) => +SLOT-IDLE+))
        ;; Error inside prep-fn unwinds via dynamic-wind and resets slot back to IDLE
        (check-exception
          (dual-slot-run-overlapped-waves!
            p 1 (lambda (_s _idx) (error "boom-prep")) gpu-fn retire-fn)
          error?)
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
        (stop-dual-slot-actors! p))
      ;; Interface adapter round-trip & default singleton lifecycle
      (let* ((iface (make-dual-slot-pipeline-iface))
             (p2    (DualSlotPipelineIface-create-pipeline iface))
             (w     (DualSlotPipelineIface-pack-word iface +SLOT-READY+ 1 5)))
        (check (DualSlotPipelineIface-word-state iface w) => +SLOT-READY+)
        (check (DualSlotPipelineIface-word-slot iface w) => 1)
        (check (DualSlotPipelineIface-word-epoch iface w) => 5)
        (check (DualSlotPipelineIface-slot-state iface p2 0) => +SLOT-IDLE+)
        (check (DualSlotPipelineIface-epoch iface p2) => 0)
        (check (DualSlotPipelineIface-gpu-owner iface p2) => -1)
        (check (DualSlotPipelineIface-closed? iface p2) => #f)
        (check (DualSlotPipelineIface-close! iface p2) => #t)
        (check (hash-table? (DualSlotPipelineIface-telemetry iface)) => #t))
      (let ((dp (ensure-default-dual-slot-pipeline!)))
        (check (eq? dp (ensure-default-dual-slot-pipeline!)) => #t)
        (check (dual-slot-begin! dp 0) => #t)
        (shutdown-default-dual-slot-pipeline!)
        (check (dual-slot-pipeline-closed? dp) => #t)
        (check (dual-slot-pipeline-slot-state dp 0) => +SLOT-IDLE+)))))

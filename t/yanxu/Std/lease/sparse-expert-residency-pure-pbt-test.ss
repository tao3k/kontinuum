;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Conformance Suite for `std/lease/sparse-expert-residency.ss`.

(import :std/test
        :tao3k/kontinuum/std/lease/sparse-expert-residency)

(export sparse-expert-residency-pure-pbt-test)

(def sparse-expert-residency-pure-pbt-test
  (test-suite "sparse-expert-residency pure PBT & C4 eviction/micro-wave safety"
    (test-case "C4 tier evictability, micro-wave partitioning, and Jacobi G4 confinement"
      (let ((pol SparseExpertResidencyGovernor.))
        (sparse-expert-telemetry-reset!)
        (check (sparse-residency-tier-evictable? pol +tier-spine-locked+) => #f)
        (check (sparse-residency-tier-evictable? pol +tier-wave-pinned+) => #f)
        (check (sparse-residency-tier-evictable? pol +tier-hot-regime+) => #t)
        (check (sparse-residency-tier-evictable? pol +tier-warm-prefetch+) => #t)
        (check (sparse-residency-tier-evictable? pol +tier-cold-mmap+) => #f)
        (check (sparse-residency-thrash-window pol) => 2)
        (check (sparse-residency-thrash-cooldown pol) => 3)

        ;; Micro-wave partitioning: 4 x 100 under budget 200 -> 2 waves; oversized single item preserved
        (let ((ws (partition-micro-waves 200 '((e1 . 100) (e2 . 100) (e3 . 100) (e4 . 100))))
              (big (partition-micro-waves 50 '((huge . 120) (small . 30)))))
          (check (length ws) => 2)
          (check (apply + (map length ws)) => 4)
          (check (length big) => 2)
          (check (caar (car big)) => 'huge))

        ;; Jacobi G4 confinement: only lookahead experts in active V_exp are admitted
        (let-values (((kept rej) (confine-jacobi-lookahead-experts '(1 3 5) '(2 3 4 5 6))))
          (check kept => '(3 5))
          (check rej => '(2 4 6)))))

    (test-case "wave-pinning, mid-flight budget drop, C4 victim order, and thrash cooldown"
      (let ((ctrl (create-sparse-expert-controller 200))
            (evicted '())
            (loaded '()))
        (sparse-expert-register-spine! ctrl 'core-spine 500)
        (for-each (lambda (e) (sparse-expert-register! ctrl 0 e 100)) '(1 2 3 4))

        ;; Over-budget sub-wave fails closed
        (let-values (((ok-over? _s) (sparse-expert-admit-sub-wave! ctrl '((0 . 1) (0 . 2) (0 . 3)))))
          (check ok-over? => #f))

        ;; Admit sub-wave 1: {1, 2} fills budget 200
        (let-values (((ok1? s1) (sparse-expert-admit-sub-wave!
                                  ctrl '((0 . 1) (0 . 2))
                                  (lambda (sl) (set! evicted (cons (sparse-expert-slot-expert-id sl) evicted)))
                                  (lambda (sl) (set! loaded (cons (sparse-expert-slot-expert-id sl) loaded))))))
          (check ok1? => #t)
          (check (sparse-expert-controller-resident-bytes ctrl) => 200)
          (check (sparse-expert-controller-pinned-bytes ctrl) => 200)
          ;; Mid-flight budget drop to 100 MUST NOT evict wave-pinned experts {1, 2}!
          (check (sparse-expert-shift-budget! ctrl 100) => 100)
          (check (sparse-expert-controller-resident-bytes ctrl) => 200)
          (check (sparse-expert-controller-pinned-bytes ctrl) => 200)
          (check (fx>= (sparse-expert-controller-prefetch-cooldown ctrl) 2) => #t)
          ;; Speculative prefetch blocked during cooldown
          (check (sparse-expert-speculative-prefetch! ctrl '(0 . 3)) => #f)
          ;; Complete wave 1 -> unpins {1, 2} to HotRegime
          (sparse-expert-complete-sub-wave! ctrl s1)
          (check (sparse-expert-controller-pinned-bytes ctrl) => 0))

        ;; Admit wave 2: {3} under budget 100 evicts both unpinned {1, 2} and loads {3}
        (let-values (((ok2? s2) (sparse-expert-admit-sub-wave! ctrl '((0 . 3)))))
          (check ok2? => #t)
          (check (sparse-expert-controller-resident-bytes ctrl) => 100)
          (sparse-expert-complete-sub-wave! ctrl s2))

        ;; Immediate re-fault of {1} triggers thrash detection & cooldown = 3
        (let-values (((ok3? s3) (sparse-expert-admit-sub-wave! ctrl '((0 . 1)))))
          (check ok3? => #t)
          (check (fx>= (sparse-expert-controller-thrash-count ctrl) 1) => #t)
          (check (sparse-expert-controller-prefetch-cooldown ctrl) => 3)
          (sparse-expert-complete-sub-wave! ctrl s3))

        ;; Raise budget to 300, drain cooldown, verify WarmPrefetch admitted and evicted before HotRegime
        (sparse-expert-shift-budget! ctrl 300)
        (for-each (lambda (_)
                    (let-values (((_ok s) (sparse-expert-admit-sub-wave! ctrl '((0 . 1)))))
                      (sparse-expert-complete-sub-wave! ctrl s)))
                  '(1 2 3))
        (check (sparse-expert-speculative-prefetch! ctrl '(0 . 4)) => #t)
        (check (sparse-expert-controller-resident-bytes ctrl) => 200)
        ;; Shrink to 100 -> WarmPrefetch expert 4 evicted strictly before HotRegime expert 1
        (let ((ev-ids '()))
          (sparse-expert-shift-budget! ctrl 100 (lambda (sl) (set! ev-ids (cons (sparse-expert-slot-expert-id sl) ev-ids))))
          (check ev-ids => '(4)))
        (let ((st (sparse-expert-controller-stats ctrl))
              (tel (sparse-expert-telemetry-snapshot)))
          (check (cdr (assq 'spine-bytes st)) => 500)
          (check (fx>= (cdr (assq 'waves-admitted tel)) 4) => #t)
          (check (fx>= (cdr (assq 'prefetch-admits tel)) 1) => #t))))

    (test-case "RAII execute-sparse-expert-routed-waves! honors expert-bytes-fn and zero-leak unpin"
      (let* ((ctrl  (create-sparse-expert-controller 200))
             (ran-w '())
             (res   (execute-sparse-expert-routed-waves!
                      ctrl
                      '((0 0 1 100) (0 1 2 100))
                      #f
                      '(1 2)
                      #f
                      (lambda (ks) (set! ran-w (cons ks ran-w)))
                      jacobi-lookahead-experts: '(2 9)
                      expert-bytes-fn: (lambda (_eid) 100))))
        (check (hash-get res "micro_waves_planned") => 1)
        (check (hash-get res "micro_waves_executed") => 1)
        (check (hash-get res "resident_bytes_after") => 200)
        (check (hash-get res "pinned_bytes_after") => 0)
        (check (hash-get res "jacobi_confined_experts") => '(2))
        (check (hash-get res "jacobi_rejected_experts") => '(9))
        (check (length ran-w) => 1)))

    (test-case "Targeted eviction keeps surviving unpinned headroom and cooldown blocks prefetch even with free budget"
      (let ((ctrl (create-sparse-expert-controller 200)))
        (for-each (lambda (eid) (sparse-expert-register! ctrl 0 eid 100)) '(1 2 3 4))
        ;; Load {1, 2} (200B total), complete -> both unpinned HotRegime
        (let-values (((ok1? s1) (sparse-expert-admit-sub-wave! ctrl '((0 . 1) (0 . 2)))))
          (check ok1? => #t)
          (sparse-expert-complete-sub-wave! ctrl s1))
        ;; Admit {3} (100B) under budget 200 -> evicts exactly 1 victim (not both!), leaving resident=200
        (let-values (((ok2? s2) (sparse-expert-admit-sub-wave! ctrl '((0 . 3)))))
          (check ok2? => #t)
          (check (sparse-expert-controller-resident-bytes ctrl) => 200)
          (sparse-expert-complete-sub-wave! ctrl s2))
        ;; Raise budget to 400 (ample headroom) while triggering thrash cooldown via immediate re-fault of evicted slot
        (let* ((ev-id (if (sparse-expert-slot-resident? (hash-ref (sparse-expert-controller-slots-ht ctrl) '(0 . 1))) 2 1)))
          (let-values (((ok3? s3) (sparse-expert-admit-sub-wave! ctrl (list (cons 0 ev-id)))))
            (check ok3? => #t)
            (sparse-expert-complete-sub-wave! ctrl s3))
          (sparse-expert-shift-budget! ctrl 400)
          (check (fx> (sparse-expert-controller-prefetch-cooldown ctrl) 0) => #t)
          ;; With 200B free headroom (< 400B budget), prefetch MUST still be blocked strictly by cooldown!
          (check (sparse-expert-speculative-prefetch! ctrl '(0 . 4)) => #f))))))

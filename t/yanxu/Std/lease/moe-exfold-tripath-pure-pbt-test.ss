;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for Loss-Gated Tri-Path MoE Prefill Router & Protected Spine N
;;; (`std/lease/moe-exfold-tripath.ss`).

(import :std/test
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/lease/moe-exfold-tripath)

(export moe-exfold-tripath-pure-pbt-test)

(def moe-exfold-tripath-pure-pbt-test
  (test-suite "Std.Lease: moe-exfold-tripath Protected Spine N, ExFold fanin cap & Audit0ULP"

    (test-case "1. Protected Spine N mask & ExFold fail-closed calibration table"
      (let ((spine (make-protected-spine-mask '(0 2 5 -1))))
        (check (.call spine .protected? 0) => #t)
        (check (.call spine .protected? 2) => #t)
        (check (.call spine .protected? 5) => #t)
        (check (.call spine .protected? 1) => #f)
        (check (.call spine .count) => 3))
      (let ((tbl (make-exfold-table '((0 10 2 9800 90) (0 10 1 9900 40)))))
        ;; Sorted by ascending loss-bps (40 before 90)
        (let ((cs (.call tbl .lookup-candidates 0 10)))
          (check (length cs) => 2)
          (check (caar cs) => 1)
          (check (caddr (car cs)) => 40))
        ;; Fail-closed rejections: self-fold, negative layer/src/dst/loss, zero/excess scale, excess loss
        (check (.call tbl .register-pair! 0 10 10 9500 10) => #f)
        (check (.call tbl .register-pair! -1 10 2 9500 10) => #f)
        (check (.call tbl .register-pair! 0 -1 2 9500 10) => #f)
        (check (.call tbl .register-pair! 0 10 -2 9500 10) => #f)
        (check (.call tbl .register-pair! 0 10 2 0 10) => #f)
        (check (.call tbl .register-pair! 0 10 2 20001 10) => #f)
        (check (.call tbl .register-pair! 0 10 2 9500 -1) => #f)
        (check (.call tbl .register-pair! 0 10 2 9500 10001) => #f)
        (check (.call tbl .size) => 1)))

    (test-case "2. Strict tri-path conservation, spine immunity, fanin saturation & cold split"
      (let* ((spine  (make-protected-spine-mask '(0 1)))
             (tbl    (make-exfold-table
                       '((0 10 1 9500 50)    ;; eligible low-loss fold into hot expert 1
                         (0 11 1 9500 50)    ;; eligible low-loss fold into hot expert 1
                         (0 12 1 9500 50)    ;; hits fanin cap=2 -> blocked to cold!
                         (0 13 1 9500 200)))) ;; loss 200 >= tau 150 -> cold!
             (router (make-tripath-moe-router tbl tau-fold-bps: 150 max-fold-fanin: 2
                                              pdscope-min-tokens: 2 cpu-i8mm-avail?: #t))
             (routes '((0 0 1  8000)   ;; tok 0 protected, hot -> gpu-hot
                       (0 1 10 7000)   ;; tok 1 protected, cold w/ low-loss cand -> MUST stay cold!
                       (0 2 10 6000)   ;; tok 2 unprotected -> exfold into 1 (fanin 1)
                       (0 3 11 6000)   ;; tok 3 unprotected -> exfold into 1 (fanin 2)
                       (0 4 12 6000)   ;; tok 4 unprotected -> fanin saturated -> cold!
                       (0 5 13 5000)   ;; tok 5 high loss -> cold (cnt=2 w/ tok 6 -> pdscope)
                       (0 6 13 5000))) ;; tok 6 high loss -> cold (pdscope)
             (res    (.call router .route-prefill routes spine '(1))))
        ;; 100% route conservation across Paths 1, 2, 3
        (check (hash-get res "total_routes") => 7)
        (check (hash-get res "hot_direct_count") => 1)
        (check (hash-get res "exfold_count") => 2)
        (check (hash-get res "cold_total_count") => 4)
        (check (fx+ (hash-get res "hot_direct_count")
                    (hash-get res "exfold_count")
                    (hash-get res "cold_total_count")) => 7)
        ;; Protected spine tok 1 stayed cold; fanin capped strictly at 2 with 1 fanin block
        (check (hash-get res "protected_cold_count") => 1)
        (check (hash-get res "max_fanin_seen") => 2)
        (check (hash-get res "fanin_blocks_count") => 1)
        ;; Cold split: expert 13 has 2 tokens >= pdscope-min-tokens(2) -> pdscope; experts 10,12 have 1 each -> dops-i8mm
        (check (hash-get res "pdscope_prefetch_count") => 2)
        (check (hash-get res "dops_i8mm_cpu_count") => 2)
        ;; Verify exact eff-weight scaling `6000 * 9500 / 10000 = 5700`
        (let ((folded (hash-get res "exfold_merged")))
          (check (length folded) => 2)
          (check (list-ref (car folded) 4) => 5700))))

    (test-case "3. Audit0ULP degeneration (tau-fold-bps == 0) & multi-layer hot-expert isolation"
      (let* ((spine   (make-protected-spine-mask '()))
             (tbl     (make-exfold-table '((0 10 1 9500 10) (1 10 1 9500 10))))
             (r0      (make-tripath-moe-router tbl tau-fold-bps: 0 max-fold-fanin: 4))
             (routes  '((0 2 10 5000) (1 3 10 5000)))
             (res0    (.call r0 .route-prefill routes spine '((0 . 1) (1 . 1))))
             ;; Multi-layer isolation: hot (0 . 1) must NOT make layer 1's expert 1 hot!
             (r1      (make-tripath-moe-router tbl tau-fold-bps: 150 max-fold-fanin: 4))
             (res-ml  (.call r1 .route-prefill routes spine '((0 . 1)))))
        (check (hash-get res0 "exfold_count") => 0)
        (check (hash-get res0 "cold_total_count") => 2)
        (check (hash-get res-ml "exfold_count") => 1)
        (check (hash-get res-ml "cold_total_count") => 1)))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `certified-envelope-sync.ss`
;;; (Law 1 x Law 4 x Law 7 Prefix-Safe Incremental O(1) Super32 Envelope Sync).

(import :std/test
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-envelope-sync)

(export certified-envelope-sync-pure-pbt-test)

(def (%make-mock-gpu-cap! write-log-box tape-log-box ticket-rc-box wait-rc-box)
  (let ((next-bid 1))
    (make-blind-gpu-device-capability
      'mock-cert-env-sync-gpu
      (lambda () 'mock-dev)
      (lambda (_d) (void))
      (lambda (_d nbytes _kind)
        (if (= nbytes 0) 0
          (let ((b next-bid)) (set! next-bid (fx+ b 1)) b)))
      (lambda (_d _p _o _l) 1)
      (lambda (_d bid off src nbytes)
        (set-box! write-log-box
                  (cons (list bid off (if (u32vector? src) (u32vector-copy src) src) nbytes)
                        (unbox write-log-box)))
        0)
      (lambda (_d _bid _off _dst _nb) 0)
      (lambda (_sd _sb _so _dd _db _do _nb) 0)
      (lambda (_d _slot _src _fm) 0)
      (lambda (_d _slot _fn _h0 _c0 _h1 _c1) 1)
      (lambda (_d tape nd)
        (set-box! tape-log-box (cons (list nd (u8vector-length tape)) (unbox tape-log-box)))
        (unbox ticket-rc-box))
      (lambda (_d _tk) 1)
      (lambda (_d _tk) (unbox wait-rc-box))
      (lambda (_d) (void)))))

(def certified-envelope-sync-pure-pbt-test
  (test-suite "certified-envelope-sync-pure-pbt"

    (test-case "ieee754-f32-exact-decoder-and-wave-ctrl-words"
      ;; Test non-degenerate exponents first (positive, negative, zero, odd/even bits)
      (check (fl< (flabs (fl- (u32-bits->f32-exact #x3F800000) 1.0)) 1e-6) => #t)
      (check (fl< (flabs (fl- (u32-bits->f32-exact #xC0200000) -2.5)) 1e-6) => #t)
      (check (fl< (flabs (fl- (u32-bits->f32-exact #x3E000000) 0.125)) 1e-6) => #t)
      (check (fl< (flabs (fl- (u32-bits->f32-exact #x40D00000) 6.5)) 1e-6) => #t)
      (check (fl= (u32-bits->f32-exact #x00000000) 0.0) => #t)
      (check (fl= (u32-bits->f32-exact #x7F800000) 1.0) => #t)
      ;; Wave ctrl word count
      (check (certified-wave-ctrl-total-words 0) => 10)
      (check (certified-wave-ctrl-total-words 1) => 10)
      (check (certified-wave-ctrl-total-words 4) => 16))

    (test-case "plan-incremental-env-sync-all-branches"
      ;; Partial tail block [RED-NEG-IE-2]: 3503 -> 109, 3520 -> 110
      (check (plan-incremental-env-sync 3503 3520 1 1 9 7 1 1) => '(109 . 110))
      ;; Equal-length overwrite [RED-NEG-IE-1]: curPrefixEp != envPrefixEp -> full-rebuild
      (check (plan-incremental-env-sync 2560 2560 2 1 8 7 1 1) => 'full-rebuild)
      ;; Rewind: indexed-n-kv > pos0 -> full-rebuild
      (check (plan-incremental-env-sync 96 64 1 1 1 1 1 1) => 'full-rebuild)
      ;; Uninitialized complete-blks == 0 -> full-rebuild
      (check (plan-incremental-env-sync 31 64 1 1 1 1 1 1) => 'full-rebuild)
      (check (plan-incremental-env-sync 0 64 1 1 1 1 1 1) => 'full-rebuild)
      ;; No complete history blocks -> noop
      (check (plan-incremental-env-sync 0 0 1 1 1 1 1 1) => 'noop)
      (check (plan-incremental-env-sync 0 31 1 1 1 1 1 1) => 'noop)
      ;; Zero-dispatch refresh on write-epoch or compaction-epoch delta
      (check (plan-incremental-env-sync 128 128 1 1 5 4 1 1) => 'zero-dispatch-refresh)
      (check (plan-incremental-env-sync 128 128 1 1 5 5 2 1) => 'zero-dispatch-refresh)
      ;; Steady-state synced -> noop
      (check (plan-incremental-env-sync 128 128 1 1 5 5 2 2) => 'noop))

    (test-case "plan-prefix-floor-env-sync-all-branches"
      ;; Incremental from valid-prefix-floor < pos0
      (check (plan-prefix-floor-env-sync 128 64 128 1 1 1 1 1 1) => '(2 . 4))
      ;; Preserves prefix floor across cursor rewind (indexed > safe-end) -> zero-dispatch-refresh
      (check (plan-prefix-floor-env-sync 128 96 96 1 1 1 1 1 1) => 'zero-dispatch-refresh)
      ;; Epoch delta on tail -> zero-dispatch-refresh
      (check (plan-prefix-floor-env-sync 96 96 96 1 1 2 1 1 1) => 'zero-dispatch-refresh)
      (check (plan-prefix-floor-env-sync 96 96 96 1 1 1 1 2 1) => 'zero-dispatch-refresh)
      ;; Fail-closed full-rebuild when safe-blks == 0 or prefix-epoch changed
      (check (plan-prefix-floor-env-sync 96 31 96 1 1 1 1 1 1) => 'full-rebuild)
      (check (plan-prefix-floor-env-sync 96 96 96 2 1 1 1 1 1) => 'full-rebuild)
      ;; Negative floor clamps to 0 -> full-rebuild
      (check (plan-prefix-floor-env-sync 96 -10 96 1 1 1 1 1 1) => 'full-rebuild)
      ;; No complete blocks -> noop
      (check (plan-prefix-floor-env-sync 0 0 31 1 1 1 1 1 1) => 'noop)
      ;; Steady-state -> noop
      (check (plan-prefix-floor-env-sync 96 96 96 1 1 1 1 1 1) => 'noop))

    (test-case "wave-ctrl-masks-and-1cb-dispatch-via-mock-blind-gpu"
      (let* ((writes (box '()))
             (tapes  (box '()))
             (tk-rc  (box 1))
             (wt-rc  (box 0))
             (cap    (%make-mock-gpu-cap! writes tapes tk-rc wt-rc)))
        (with-blind-gpu-device-capability
          cap
          (lambda ()
            (let* ((prog (gpu-prog-create #f 4096))
                   (wctrl-buf (gpu-prog-alloc-raw-buf! prog 128 0))
                   (wctrl-u32 (make-u32vector 16 0))
                   (layers (vector (vector 0.125 128) (vector 0.0625 256))))
              ;; 1. Negative wave-ctrl-buf-id skips write
              (certified-write-wave-ctrl-cert-table!
                prog -1 wctrl-u32 BoundedKlCert. 4 #f layers 7 #t
                (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1)))
              (check (null? (unbox writes)) => #t)
              ;; 2. Active cert table with allow-skip? = #t and 2 layers
              (certified-write-wave-ctrl-cert-table!
                prog wctrl-buf wctrl-u32 BoundedKlCert. 4 #f layers 7 #t
                (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1)))
              (check (u32vector-ref wctrl-u32 6) => 1)
              (check (u32vector-ref wctrl-u32 7) => 7)
              (check (fx> (u32vector-ref wctrl-u32 4) 0) => #t)
              (check (fx> (u32vector-ref wctrl-u32 8) 0) => #t)
              ;; 3. allow-skip? = #f zeroes cert flags and per-layer eps
              (certified-write-wave-ctrl-cert-table!
                prog wctrl-buf wctrl-u32 BoundedKlCert. 4 #f layers 9 #f
                (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1)))
              (check (u32vector-ref wctrl-u32 6) => 0)
              (check (u32vector-ref wctrl-u32 4) => 0)
              (check (u32vector-ref wctrl-u32 8) => 0)
              ;; 4. Empty layers (nl = 0) writes fallback slot [8..9]
              (certified-write-wave-ctrl-cert-table!
                prog wctrl-buf wctrl-u32 ZeroUlpExactCert. 4 #f '#() 3 #t
                (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1)))
              (check (u32vector-ref wctrl-u32 8) => 0)
              ;; 5. Org anchors mask (offset 0) & excludes mask (offset aw * 4 = 8)
              (let* ((anc-cnts (box '()))
                     (mlayers (vector (vector 2 64 55)))
                     (n-anc (certified-upload-org-anchors-mask!
                              prog mlayers '(-1 0 0 31 32 63 64 'bad)
                              (lambda (s) (vector-ref s 0))
                              (lambda (s) (vector-ref s 1))
                              (lambda (s) (vector-ref s 2))
                              (lambda (_s c) (set-box! anc-cnts (cons c (unbox anc-cnts))))))
                     (anc-write (car (unbox writes)))
                     (n-exc (certified-upload-org-excludes-mask!
                              prog mlayers '(-2 1 1 33 65)
                              (lambda (s) (vector-ref s 0))
                              (lambda (s) (vector-ref s 1))
                              (lambda (s) (vector-ref s 2))))
                     (exc-write (car (unbox writes))))
                (check n-anc => 4)
                (check (unbox anc-cnts) => '(4))
                (check (cadr anc-write) => 0)
                (check (u32vector-ref (caddr anc-write) 0) => (fxior 1 (fxarithmetic-shift-left 1 31)))
                (check (u32vector-ref (caddr anc-write) 1) => (fxior 1 (fxarithmetic-shift-left 1 31)))
                (check n-exc => 2)
                ;; Strict disjointness: exclude mask written at byte offset aw*4 = 8
                (check (cadr exc-write) => 8)
                (check (u32vector-ref (caddr exc-write) 0) => 2)
                (check (u32vector-ref (caddr exc-write) 1) => 2))
              ;; 6. certified-env-dispatch-range-1cb!
              (let ((synced (box '()))
                    (dlayers (vector (vector 10 11 12 4 128 512 16))))
                ;; Empty layers / non-positive seq-len -> #t, no submit
                (check (certified-env-dispatch-range-1cb!
                         prog 1 wctrl-buf '#() 0 4 128 #t
                         (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1))
                         (lambda (s) (vector-ref s 2)) (lambda (s) (vector-ref s 3))
                         (lambda (s) (vector-ref s 4)) (lambda (s) (vector-ref s 5))
                         (lambda (s) (vector-ref s 6)) (lambda _ (void)))
                       => #t)
                (check (null? (unbox tapes)) => #t)
                ;; Zero-span (start-blk >= end-blk) -> #t, no submit
                (check (certified-env-dispatch-range-1cb!
                         prog 1 wctrl-buf dlayers 4 4 128 #f
                         (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1))
                         (lambda (s) (vector-ref s 2)) (lambda (s) (vector-ref s 3))
                         (lambda (s) (vector-ref s 4)) (lambda (s) (vector-ref s 5))
                         (lambda (s) (vector-ref s 6)) (lambda _ (void)))
                       => #t)
                (check (null? (unbox tapes)) => #t)
                ;; Normal range [2..5) with seq-len 170 -> floor(170/32)*32 = 160 valid prefix floor
                (check (certified-env-dispatch-range-1cb!
                         prog 1 wctrl-buf dlayers 2 5 170 #f
                         (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1))
                         (lambda (s) (vector-ref s 2)) (lambda (s) (vector-ref s 3))
                         (lambda (s) (vector-ref s 4)) (lambda (s) (vector-ref s 5))
                         (lambda (s) (vector-ref s 6))
                         (lambda (_s f? ns el _e _c _p)
                           (set-box! synced (cons (list f? ns el) (unbox synced)))))
                       => #t)
                (check (length (unbox tapes)) => 1)
                (check (car (unbox synced)) => '(#f 3 170))
                (check (gpu-prog-emuu-kv-valid-prefix-floor prog) => 160)
                ;; end-blk = 0 uses full max-nb; wait error rc=1 returns #f and does not advance floor
                (set-box! wt-rc 1)
                (check (certified-env-dispatch-range-1cb!
                         prog 1 wctrl-buf dlayers 0 0 256 #t
                         (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1))
                         (lambda (s) (vector-ref s 2)) (lambda (s) (vector-ref s 3))
                         (lambda (s) (vector-ref s 4)) (lambda (s) (vector-ref s 5))
                         (lambda (s) (vector-ref s 6)) (lambda _ (void)))
                       => #f)
                (check (gpu-prog-emuu-kv-valid-prefix-floor prog) => 160)
                ;; Negative ticket returns #f
                (set-box! wt-rc 0)
                (set-box! tk-rc -1)
                (check (certified-env-dispatch-range-1cb!
                         prog 1 wctrl-buf dlayers 0 2 256 #t
                         (lambda (s) (vector-ref s 0)) (lambda (s) (vector-ref s 1))
                         (lambda (s) (vector-ref s 2)) (lambda (s) (vector-ref s 3))
                         (lambda (s) (vector-ref s 4)) (lambda (s) (vector-ref s 5))
                         (lambda (s) (vector-ref s 6)) (lambda _ (void)))
                       => #f))
              (gpu-prog-close! prog))))))))

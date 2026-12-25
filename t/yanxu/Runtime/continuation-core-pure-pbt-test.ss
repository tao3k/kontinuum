;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for `runtime/concurrency/continuation-core.ss`.

(import :std/test
        :tao3k/kontinuum/runtime/concurrency/continuation-core)

(export continuation-core-pure-pbt-test)

(def continuation-core-pure-pbt-test
  (test-suite "continuation-core-pure-pbt"

    (test-case "affine resource capture, clone rollback, linear rejection, and drop resilience"
      ;; Invalid non-procedure clone-fn fails closed
      (check-exception
        (with-continuation-resource 'bad 'h 42 (lambda (_) (void)) (lambda () 'nope))
        true)
      ;; Normal exit drops once; capture inside sentinel is LIFO innermost-first
      (let ((drops '())
            (clones '())
            (captured '()))
        (with-resource-sentinel 's0
          (lambda ()
            (with-continuation-resource
              'r1 'h1
              (lambda (h) (set! clones (cons h clones)))
              (lambda (h) (set! drops (cons h drops)))
              (lambda ()
                (with-continuation-resource
                  'r2 'h2
                  (lambda (h) (set! clones (cons h clones)))
                  (lambda (h) (set! drops (cons h drops)))
                  (lambda ()
                    (set! captured (capture-continuation-resources 's0))
                    'ok))))))
        (check (map continuation-resource-id captured) => '(r2 r1))
        (check drops => '(h1 h2))
        (check (resources-cloneable? captured) => #t)
        ;; Clone happy path
        (check (clone-continuation-resources! captured) => 2)
        (check (length clones) => 2))
      ;; Uncloneable linear handle rejected BEFORE calling any clone-fn
      (let* ((called? #f)
             (r-ok  (make-continuation-resource 'ok 'h1 (lambda (_) (set! called? #t)) (lambda (_) (void))))
             (r-lin (make-continuation-resource 'lin 'h2 #f (lambda (_) (void)))))
        (check (resources-cloneable? (list r-ok r-lin)) => #f)
        (let ((err (with-catch identity (lambda () (clone-continuation-resources! (list r-ok r-lin)) #f))))
          (check (continuation-clone-error? err) => #t)
          (check (continuation-clone-error-reason err) => 'uncloneable-linear-resource)
          (check (continuation-clone-error-resource-id err) => 'lin)
          (check called? => #f)))
      ;; Partial clone failure rolls back already-cloned handles in LIFO order
      (let* ((rc1 1)
             (r1 (make-continuation-resource 'r1 'h1
                   (lambda (_) (set! rc1 (fx+ rc1 1)))
                   (lambda (_) (set! rc1 (fx- rc1 1)))))
             (r2 (make-continuation-resource 'r2 'h2
                   (lambda (_) (error "boom-clone"))
                   (lambda (_) (void)))))
        (check-exception (clone-continuation-resources! (list r1 r2)) true)
        (check rc1 => 1))
      ;; drop-continuation-resources! still drops remaining handles when first drop raises
      (let* ((dropped2? #f)
             (r1 (make-continuation-resource 'r1 'h1 #f (lambda (_) (error "drop-err-1"))))
             (r2 (make-continuation-resource 'r2 'h2 #f (lambda (_) (set! dropped2? #t)))))
        (check-exception (drop-continuation-resources! (list r1 r2)) true)
        (check dropped2? => #t)))

    (test-case "frame demand descriptor capture, static descriptor merge, watermarks, stamps, and pmin"
      (let* ((static-d (make-frame-demand-descriptor
                         '(f-s1 f-s2) #f 10 6 10 "digest-static" 4 '(res-s) '((f-s1 . 14))))
             (desc
               (with-demand-sentinel 'd0
                 (lambda ()
                   (with-frame-code-stamp "digest-outer" 2
                     (lambda ()
                       (with-frame-watermarks -3 8
                         (lambda ()
                           (with-frame-static-descriptor static-d
                             (lambda ()
                               (with-demand-reads '(f-a f-b f-a)
                                 (lambda ()
                                   (with-demand-read-at 'f-pos 30
                                     (lambda ()
                                       (with-demand-read-at 'f-pos 12
                                         (lambda ()
                                           (with-demand-read-at 'f-neg -5
                                             (lambda ()
                                               (with-frame-watermarks 15 5
                                                 (lambda ()
                                                   (with-frame-code-stamp "digest-inner" 9
                                                     (lambda ()
                                                       (capture-frame-demand-descriptor
                                                         'd0
                                                         (list (make-continuation-resource 'slab1 'h #f (lambda (_) (void)))))))))))))))))))))))))))
        (check (frame-demand-descriptor-opaque-top? desc) => #f)
        (check (frame-demand-descriptor-sse-flushed desc) => 15)
        (check (frame-demand-descriptor-tool-commit-floor desc) => 10)
        (check (frame-demand-descriptor-barrier-floor desc) => 15)
        ;; Innermost stamp wins
        (check (frame-demand-descriptor-code-digest desc) => "digest-inner")
        (check (frame-demand-descriptor-schema-epoch desc) => 9)
        (check (frame-demand-descriptor-resource-ids desc) => '(slab1))
        ;; Frontier closed & in-cone & surgical p_min
        (check (frame-demand-frontier-closed? desc '(f-s1 f-s2 f-a f-b f-pos f-neg)) => #t)
        (check (frame-demand-frontier-closed? desc '(f-s1 f-a)) => #f)
        (check (frame-demand-in-cone? desc 'f-pos) => #t)
        (check (frame-demand-in-cone? desc 'f-unrelated) => #f)
        (check (frame-demand-pmin desc '()) => #f)
        (check (frame-demand-pmin desc '(f-unrelated)) => #f)
        (check (frame-demand-pmin desc '(f-pos f-s1)) => 12)
        (check (frame-demand-pmin desc '(f-s2)) => 0)
        (check (frame-demand-pmin desc '(f-neg)) => 0)
        ;; ASCENT EDB row projection (non-opaque)
        (let ((rows (frame-demand->ascent-rows 'k1 desc)))
          (check (cdr (assq 'cont_opaque rows)) => '())
          (check (cdr (assq 'cont_barrier rows)) => '((k1 15 15 10)))
          (check (cdr (assq 'cont_stamp rows)) => '((k1 "digest-inner" 9)))
          (check (cdr (assq 'cont_resource rows)) => '((k1 slab1))))
        ;; Migration admission boundaries
        (check (frame-migration-admitted? desc "digest-inner" 9) => #t)
        (check (frame-migration-admitted? desc "digest-inner" 10) => #f)
        (check (frame-migration-admitted? desc "digest-other" 9) => #f)
        (check (frame-migration-admitted? desc "" 0) => #f))
      ;; Opaque foreign effect widens to Top
      (let ((od (with-demand-sentinel 'd1
                  (lambda ()
                    (with-opaque-foreign-effect
                      (lambda ()
                        (capture-frame-demand-descriptor 'd1)))))))
        (check (frame-demand-descriptor-opaque-top? od) => #t)
        (check (frame-demand-frontier-closed? od '(f1 f2)) => #f)
        (check (frame-demand-in-cone? od 'any-fact) => #t)
        (check (frame-demand-pmin od '()) => #f)
        (check (frame-demand-pmin od '(any-fact)) => 0)
        (check (cdr (assq 'cont_opaque (frame-demand->ascent-rows 'k2 od))) => '((k2)))))

    (test-case "barrier floor, QSA rewind, sparse crossover, DRed crossover, and CALM quorum"
      (check (unified-barrier-floor -5 -2) => 0)
      (check (unified-barrier-floor 12 20) => 20)
      (check (rewind-cut-admitted? 20 12 20) => #t)
      (check (rewind-cut-admitted? 19 12 20) => #f)
      ;; QSA rewind complete blocks & tail tokens
      (check (qsa-rewind-complete-blocks -1) => 0)
      (check (qsa-rewind-complete-blocks 0) => 0)
      (check (qsa-rewind-complete-blocks 11) => 2)
      (check (qsa-rewind-tail-tokens -1) => 0)
      (check (qsa-rewind-tail-tokens 0) => 0)
      (check (qsa-rewind-tail-tokens 11) => 3)
      (check (qsa-rewind-tail-tokens 12) => 0)
      ;; QSA sparse crossover
      (check (qsa-should-use-sparse? 100 100 0) => #f)
      (check (qsa-should-use-sparse? 110 100 10) => #f)
      (check (qsa-should-use-sparse? 111 100 10) => #t)
      (check (qsa-should-use-sparse? 101 100 -5) => #t)
      ;; DRed incremental crossover: 2*|A| + c < |E|
      (check (dred-should-use-incremental? 1 0 0) => #f)
      (check (dred-should-use-incremental? 4 10 2) => #f)
      (check (dred-should-use-incremental? 3 10 3) => #t)
      (check (dred-should-use-incremental? -2 1 -1) => #t)
      ;; CALM quorum distinct issuer deduplication
      (check (calm-quorum-reached? '() 0) => #t)
      (check (calm-quorum-reached? '() 1) => #f)
      (check (calm-quorum-reached? '(7 7 7) 2) => #f)
      (check (calm-quorum-reached? '(7 7 8) 2) => #t)
      (check (calm-quorum-reached? '(a b c) 3) => #t))))

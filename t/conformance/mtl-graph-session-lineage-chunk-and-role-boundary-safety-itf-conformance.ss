;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/mtl-graph/session-lineage.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/mtl-graph/session-lineage)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (cf-error-message-contains? thunk needle)
  (with-catch
    (lambda (e)
      (let ((msg (call-with-output-string (lambda (p) (display-exception e p)))))
        (let ((ml (string-length msg))
              (nl (string-length needle)))
          (let lp ((i 0))
            (cond
              ((fx> (fx+ i nl) ml) #f)
              ((string=? (substring msg i (fx+ i nl)) needle) #t)
              (else (lp (fx+ i 1))))))))
    (lambda ()
      (thunk)
      #f)))

(def (%mock-encode _tok text)
  (let ((n (string-length text)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (lp (fx+ i 1) (cons (fx+ 100 (char->integer (string-ref text i))) acc))))))

(def (%slices-cover-exact? slices n-pf chunk)
  (let lp ((xs slices) (pos 0))
    (if (null? xs)
      (fx= pos n-pf)
      (let ((c0 (caar xs))
            (cb (cdar xs)))
        (and (fx= c0 pos)
             (fx> cb 0)
             (fx<= cb chunk)
             (lp (cdr xs) (fx+ pos cb)))))))

(.def (MtlGraphSessionLineageSpec. @ ConformanceFunflowSpec.)
  target-name:          "mtl-graph-session-lineage-chunk-and-role-boundary-safety"
  source-path:          "models/mtl-graph/session-lineage.ss"
  boundary-probe-id:    "mtl-graph-session-lineage-chunk-and-role-boundary-safety:session-vec-slot-cap-chunk-slices-and-role-tokens-bounds"
  concurrency-probe-id: "mtl-graph-session-lineage-chunk-and-role-boundary-safety:concurrent-8thread-session-chunk-and-role-token-storm"
  attack-probe-id:      "mtl-graph-session-lineage-chunk-and-role-boundary-safety:attack:slot-cap-overflow-neg-epoch-or-neg-token-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sc  (cf-jint (cf-jref st "slotCap")))
           (pid (cf-jint (cf-jref st "parentId")))
           (ep  (cf-jint (cf-jref st "epoch")))
           (np  (cf-jint (cf-jref st "nPrefill")))
           (cs  (cf-jint (cf-jref st "chunkSize")))
           (ot? (cf-jbool (cf-jref st "openThinkAfter")))
           (sls (mtl-graph-session-chunk-slices np cs))
           (rids (mtl-graph-session-build-role-update-tokens #f %mock-encode "hello" ot?)))
      (cf-assert-true! "replay-slot-cap-valid" (mtl-graph-session-slot-cap-valid? sc))
      (cf-assert-true! "replay-snap-args-valid" (mtl-graph-session-snapshot-args-valid? pid ep))
      (cf-assert-true! "replay-slices-cover" (%slices-cover-exact? sls np cs))
      (cf-assert-true! "replay-role-ids-valid" (mtl-graph-session-token-list? rids))
      (cf-assert-eq! "replay-role-prefix-think-end" (car rids) +chatml-think-end-token+)
      (cf-assert-eq! "replay-role-prefix-im-end" (cadr rids) +chatml-im-end-token+)))

  boundary-check!:
  (lambda ()
    ;; 1. Session vector, token list, slot-cap, and snapshot args validators
    (let ((valid-inactive-sess (make-vector +session-min-vector-len+ #f))
          (short-sess          (make-vector (fx- +session-min-vector-len+ 1) #f)))
      (cf-assert-true! "sess-vec-ok" (mtl-graph-session-vector? valid-inactive-sess))
      (cf-assert-false! "sess-vec-short-rej" (mtl-graph-session-vector? short-sess))
      (cf-assert-false! "sess-vec-nonvec-rej" (mtl-graph-session-vector? 'bad))

      (cf-assert-true! "toks-empty-ok" (mtl-graph-session-token-list? '()))
      (cf-assert-true! "toks-valid-ok" (mtl-graph-session-token-list? '(0 1 248045 248069)))
      (cf-assert-false! "toks-neg-rej" (mtl-graph-session-token-list? '(1 -1 2)))
      (cf-assert-false! "toks-str-rej" (mtl-graph-session-token-list? '(1 "2")))
      (cf-assert-false! "toks-nonlist-rej" (mtl-graph-session-token-list? 42))

      (cf-assert-true! "slot-cap-1-ok" (mtl-graph-session-slot-cap-valid? 1))
      (cf-assert-true! "slot-cap-64-ok" (mtl-graph-session-slot-cap-valid? +session-gdn-max-slot-cap+))
      (cf-assert-false! "slot-cap-0-rej" (mtl-graph-session-slot-cap-valid? 0))
      (cf-assert-false! "slot-cap-65-rej" (mtl-graph-session-slot-cap-valid? 65))
      (cf-assert-false! "slot-cap-sym-rej" (mtl-graph-session-slot-cap-valid? 'four))

      (cf-assert-true! "snap-args-root-ok" (mtl-graph-session-snapshot-args-valid? -1 1))
      (cf-assert-true! "snap-args-child-ok" (mtl-graph-session-snapshot-args-valid? 3 9))
      (cf-assert-false! "snap-args-parent-oob-rej" (mtl-graph-session-snapshot-args-valid? -2 1))
      (cf-assert-false! "snap-args-epoch-0-rej" (mtl-graph-session-snapshot-args-valid? -1 0))

      ;; 2. Deterministic wave chunk partitioning
      (cf-assert-eq! "chunks-0" (length (mtl-graph-session-chunk-slices 0 64)) 0)
      (cf-assert-true! "chunks-64" (equal? (mtl-graph-session-chunk-slices 64 64) '((0 . 64))))
      (cf-assert-true! "chunks-130"
        (equal? (mtl-graph-session-chunk-slices 130 64)
                '((0 . 64) (64 . 64) (128 . 2))))
      (cf-assert-rejects! "chunks-neg-npf-rej"
        (lambda () (mtl-graph-session-chunk-slices -1 64)))
      (cf-assert-rejects! "chunks-zero-chunk-rej"
        (lambda () (mtl-graph-session-chunk-slices 10 0)))

      ;; 3. ChatML role-boundary token assembly
      (let ((closed (mtl-graph-session-build-role-update-tokens #f %mock-encode "update" #f))
            (opened (mtl-graph-session-build-role-update-tokens #f %mock-encode "update" #t)))
        (cf-assert-true! "role-closed-valid" (mtl-graph-session-token-list? closed))
        (cf-assert-true! "role-opened-valid" (mtl-graph-session-token-list? opened))
        (cf-assert-true! "role-closed-longer" (fx> (length closed) (length opened)))
        (cf-assert-true! "role-has-im-start" (if (memv +chatml-im-start-token+ closed) #t #f))
        (cf-assert-true! "role-has-think-start" (if (memv +chatml-think-start-token+ opened) #t #f)))
      (cf-assert-rejects! "role-bad-enc-rej"
        (lambda () (mtl-graph-session-build-role-update-tokens #f 'not-proc "hi" #f)))
      (cf-assert-rejects! "role-bad-text-rej"
        (lambda () (mtl-graph-session-build-role-update-tokens #f %mock-encode 123 #f)))
      (cf-assert-rejects! "role-bad-flag-rej"
        (lambda () (mtl-graph-session-build-role-update-tokens #f %mock-encode "hi" 'yes)))
      (cf-assert-rejects! "role-neg-encoded-tok-rej"
        (lambda () (mtl-graph-session-build-role-update-tokens #f (lambda (_t _s) '(-5)) "hi" #f)))

      ;; 4. Live session-entry fail-closed checks (zero GPU required)
      (cf-assert-eq! "inject-inactive-zero"
        (mtl-graph-session-inject-tokens! valid-inactive-sess '(10 20)) 0)
      (cf-assert-eq! "inject-empty-zero"
        (mtl-graph-session-inject-tokens! valid-inactive-sess '()) 0)
      (cf-assert-rejects! "inject-bad-sess-rej"
        (lambda () (mtl-graph-session-inject-tokens! short-sess '(10))))
      (cf-assert-rejects! "inject-neg-tok-rej"
        (lambda () (mtl-graph-session-inject-tokens! valid-inactive-sess '(-1))))
      (cf-assert-rejects! "attach-bad-sess-rej"
        (lambda () (mtl-graph-session-attach-gdn-pool! short-sess 4)))
      (cf-assert-rejects! "attach-bad-cap-0-rej"
        (lambda () (mtl-graph-session-attach-gdn-pool! valid-inactive-sess 0)))
      (cf-assert-rejects! "attach-bad-cap-65-rej"
        (lambda () (mtl-graph-session-attach-gdn-pool! valid-inactive-sess 65)))
      (cf-assert-rejects! "gdn-pool-bad-sess-rej"
        (lambda () (mtl-graph-session-gdn-pool short-sess)))
      (cf-assert-rejects! "snapshot-bad-sess-rej"
        (lambda () (mtl-graph-session-snapshot-slot! short-sess -1 1)))
      (cf-assert-rejects! "snapshot-bad-epoch-rej"
        (lambda () (mtl-graph-session-snapshot-slot! valid-inactive-sess -1 0)))
      (cf-assert-rejects! "rewind-bad-sess-rej"
        (lambda () (mtl-graph-session-rewind-slot-with-role-update! short-sess %mock-encode 0 0 "hi")))
      (cf-assert-rejects! "rewind-bad-enc-rej"
        (lambda () (mtl-graph-session-rewind-slot-with-role-update! valid-inactive-sess 'bad 0 0 "hi")))
      (cf-assert-rejects! "rewind-neg-slot-rej"
        (lambda () (mtl-graph-session-rewind-slot-with-role-update! valid-inactive-sess %mock-encode -1 0 "hi")))
      (cf-assert-true! "rewind-neg-floor-msg"
        (cf-error-message-contains?
          (lambda () (mtl-graph-session-rewind-slot-with-role-update! valid-inactive-sess %mock-encode 0 -1 99))
          "unified-floor"))
      (cf-assert-true! "rewind-valid-floor-reaches-text-msg"
        (cf-error-message-contains?
          (lambda () (mtl-graph-session-rewind-slot-with-role-update! valid-inactive-sess %mock-encode 0 0 99))
          "update-text"))
      (cf-assert-true! "rewind-valid-text-reaches-flag-msg"
        (cf-error-message-contains?
          (lambda () (mtl-graph-session-rewind-slot-with-role-update! valid-inactive-sess %mock-encode 0 0 "hi" 'bad))
          "open-think-after?"))))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx _w i)
    (let* ((np   (fx+ 1 (fxmodulo (fx* i 19) 195)))
           (sls  (mtl-graph-session-chunk-slices np +session-inject-chunk-size+))
           (rids (mtl-graph-session-build-role-update-tokens #f %mock-encode "delta" (even? i))))
      (cf-assert-true! "conc-slices-cover" (%slices-cover-exact? sls np +session-inject-chunk-size+))
      (cf-assert-true! "conc-role-toks-valid" (mtl-graph-session-token-list? rids))
      (cf-assert-false! "conc-cap-65-rej" (mtl-graph-session-slot-cap-valid? 65))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sc  (cf-jint (cf-jref final-st "slotCap")))
          (pid (cf-jint (cf-jref final-st "parentId")))
          (ep  (cf-jint (cf-jref final-st "epoch")))
          (np  (cf-jint (cf-jref final-st "nPrefill")))
          (cs  (cf-jint (cf-jref final-st "chunkSize")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< sc 1) (fx> sc 64) (fx< pid -1) (fx< ep 1) (fx< np 0) (fx< cs 1))
        (cf-assert-false! "attack-slot-cap-oob" (mtl-graph-session-slot-cap-valid? sc))
        (cf-assert-false! "attack-snap-args-oob" (mtl-graph-session-snapshot-args-valid? pid ep))
        (cf-assert-rejects! "attack-chunk-oob"
          (lambda () (mtl-graph-session-chunk-slices np cs)))))))

(def (main . args)
  (conformance-funflow-main! MtlGraphSessionLineageSpec. args))

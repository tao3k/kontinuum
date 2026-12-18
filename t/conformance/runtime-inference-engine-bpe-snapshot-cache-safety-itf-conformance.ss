;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/inference-engine/bpe-snapshot-cache.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/algorithms/cold-boot-and-mmap-prefill-policy
                 +artifact-cache-magic+
                 +artifact-cache-version+)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-create-directory*
                 host-storage-delete-file
                 host-storage-file-exists?
                 host-storage-path-expand
                 host-storage-write-file-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-directory)
        :tao3k/kontinuum/runtime/inference-engine/bpe-snapshot-cache)

(include "conformance-funflow-runner.ss")

(.def (RuntimeInferenceEngineBpeSnapshotCacheSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-inference-engine-bpe-snapshot-cache-safety"
  source-path:          "runtime/inference-engine/bpe-snapshot-cache.ss"
  boundary-probe-id:    "runtime-inference-engine-bpe-snapshot-cache-safety:bounds"
  concurrency-probe-id: "runtime-inference-engine-bpe-snapshot-cache-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"   (bpe-snapshot-cache-sealed?))
    (cf-assert-true! "contract" (object? BpeSnapshotCacheContract.))
    (cf-assert-eq!   "hdr-32"   (.@ BpeSnapshotCacheContract. header-bytes) 32)
    (cf-assert-eq!   "arity-19" (.@ BpeSnapshotCacheContract. fields-arity) 19)
    (cf-assert-eq!   "const-h"  +kbpe-header-bytes+ 32)
    (cf-assert-eq!   "const-a"  +kbpe-fields-arity+ 19)

    ;; 2. O(1) header prefilter admissibility boundaries
    (let ((mag +artifact-cache-magic+)
          (ver +artifact-cache-version+))
      (cf-assert-true!  "hdr-ok"     (bpe-snapshot-header-admissible? mag ver 128 1700000 128 1700000 64 96 12345 12345))
      (cf-assert-false! "hdr-bmag"   (bpe-snapshot-header-admissible? 0 ver 128 1700000 128 1700000 64 96 12345 12345))
      (cf-assert-false! "hdr-bver"   (bpe-snapshot-header-admissible? mag 0 128 1700000 128 1700000 64 96 12345 12345))
      (cf-assert-false! "hdr-sz0"    (bpe-snapshot-header-admissible? mag ver 0 1700000 0 1700000 64 96 12345 12345))
      (cf-assert-false! "hdr-mtneg"  (bpe-snapshot-header-admissible? mag ver 128 -1 128 -1 64 96 12345 12345))
      (cf-assert-false! "hdr-szdrf"  (bpe-snapshot-header-admissible? mag ver 128 1700000 129 1700000 64 96 12345 12345))
      (cf-assert-false! "hdr-mtdrf"  (bpe-snapshot-header-admissible? mag ver 128 1700000 128 1700001 64 96 12345 12345))
      (cf-assert-false! "hdr-pl0"    (bpe-snapshot-header-admissible? mag ver 128 1700000 128 1700000 0 32 12345 12345))
      (cf-assert-false! "hdr-plhi"   (bpe-snapshot-header-admissible? mag ver 128 1700000 128 1700000 (fx+ +kbpe-max-payload-bytes+ 1) (fx+ +kbpe-max-payload-bytes+ 33) 12345 12345))
      (cf-assert-false! "hdr-totbad" (bpe-snapshot-header-admissible? mag ver 128 1700000 128 1700000 64 95 12345 12345))
      (cf-assert-false! "hdr-digbad" (bpe-snapshot-header-admissible? mag ver 128 1700000 128 1700000 64 96 12345 99999)))

    ;; 3. Live save -> load -> source-size drift rejection -> cleanup
    (reset-bpe-snapshot-cache-fault-count!)
    (cf-assert-eq! "fault-0" (bpe-snapshot-cache-fault-count) 0)
    (cf-assert-false! "empty-path" (bpe-snapshot-cache-try-load ""))
    (let* ((tmp-dir  (host-storage-path-expand ".cache/tmp-bpe-conformance" (host-process-current-directory)))
           (src-path (host-storage-path-expand "dummy-tok.json" tmp-dir))
           (vec19    (make-vector 19 42))
           (vec18    (make-vector 18 42)))
      (vector-set! vec19 0 "bpe-conformance-v1")
      (vector-set! vec19 18 9001)
      (host-storage-create-directory* tmp-dir)
      (unwind-protect
        (begin
          (host-storage-write-file-u8vector src-path (string->bytes "{\"vocab\":1}"))
          ;; Wrong arity ignored
          (bpe-snapshot-cache-save! src-path vec18)
          ;; Valid 19-field save & verified load
          (bpe-snapshot-cache-save! src-path vec19)
          (let ((loaded (bpe-snapshot-cache-try-load src-path)))
            (cf-assert-true! "loaded-vec" (and (vector? loaded) (fx= (vector-length loaded) 19)))
            (cf-assert-true! "loaded-0"   (string=? (vector-ref loaded 0) "bpe-conformance-v1"))
            (cf-assert-eq!   "loaded-18"  (vector-ref loaded 18) 9001))
          ;; Drift source size -> fail-closed rejection
          (host-storage-write-file-u8vector src-path (string->bytes "{\"vocab\":1,\"extra\":2}"))
          (cf-assert-false! "drift-rej" (bpe-snapshot-cache-try-load src-path)))
        (when (host-storage-file-exists? src-path)
          (host-storage-delete-file src-path)))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (bpe-snapshot-cache-sealed?))
    (cf-assert-true! "p8-hdr"
      (bpe-snapshot-header-admissible? +artifact-cache-magic+ +artifact-cache-version+
                                       (fx+ 64 wid) 1700000 (fx+ 64 wid) 1700000
                                       128 160 (fx+ 100 wid) (fx+ 100 wid))))

  check-state!:
  (lambda (st tag)
    (let ((snaps  (cf-st-get st "validatedSnapshots" -1))
          (hb     (cf-st-get st "headerBytes" 0))
          (ar     (cf-st-get st "fieldsArity" 0))
          (dig-ok (cf-st-get st "digestMatched" #f))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true! (string-append tag ":snaps")  (and (fx>= snaps 0) (fx<= snaps 5)))
      (cf-assert-eq!   (string-append tag ":hb")     hb +kbpe-header-bytes+)
      (cf-assert-eq!   (string-append tag ":arity")  ar +kbpe-fields-arity+)
      (cf-assert-true! (string-append tag ":sealed") (and sealed (bpe-snapshot-cache-sealed?)))
      (cf-assert-true! (string-append tag ":hdr")
        (bpe-snapshot-header-admissible? +artifact-cache-magic+ +artifact-cache-version+
                                         128 1700000 128 1700000 64 (fx+ hb 64) 77 (if dig-ok 77 99)))
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeInferenceEngineBpeSnapshotCacheSafetySpec. args))

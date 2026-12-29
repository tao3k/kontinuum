;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `POST /v1/timelines/diff-snapshots`
;;; (`server/http-plane/features/microkernel-gateway/incremental-witness.ss`).
;;; Core WitnessTree dirty-cone patching and snapshot diff engine live in
;;; `Runtime.residency` `(residency +incremental-witness)`.

(import :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness)

(export +incremental-witness-route-method+
        +incremental-witness-route-path+
        +incremental-witness-max-path-bytes+
        +incremental-witness-max-body-bytes+
        incremental-witness-route-match?
        incremental-witness-snapshot-ref-valid?
        incremental-witness-validate-diff-request
        incremental-witness-route-sealed?
        dispatch-policy-incremental-proof-route)

(declare (block) (standard-bindings) (extended-bindings))

(def +incremental-witness-route-method+    "POST")
(def +incremental-witness-route-path+      "/v1/timelines/diff-snapshots")
(def +incremental-witness-live-sentinel+   "live")
(def +incremental-witness-content-type+    "application/json")
(def +incremental-witness-max-path-bytes+  4096)
(def +incremental-witness-max-body-bytes+  65536)

;; Pre-serialized immutable error payloads (zero hash-copy / JSON alloc on error path).
(def +inc-err-body-too-large+
  (tl-to-json (hash ("ok" #f) ("error" "request-body-too-large"))))
(def +inc-err-invalid-json+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-json-body"))))
(def +inc-err-invalid-param+
  (tl-to-json (hash ("ok" #f) ("error" "invalid-diff-snapshots-parameter"))))

(def (incremental-witness-route-match? method path) => :boolean
  (and (string? method)
       (string? path)
       (string=? method +incremental-witness-route-method+)
       (string=? path +incremental-witness-route-path+)))

;; Single-pass zero-alloc snapshot reference validator:
;; rejects empty, oversized, control-character, and `..` path-segment traversal refs.
(def (incremental-witness-snapshot-ref-valid? ref) => :boolean
  (if (not (string? ref))
    #f
    (let ((n (string-length ref)))
      (cond
       ((or (fx= n 0) (fx> n +incremental-witness-max-path-bytes+)) #f)
       ((string=? ref +incremental-witness-live-sentinel+) #t)
       (else
        (if (let lp ((i 0) (seg-start 0) (non-ws? #f))
              (if (fx= i n)
                (and non-ws?
                     (not (and (fx= (fx- n seg-start) 2)
                               (char=? (string-ref ref seg-start) #\.)
                               (char=? (string-ref ref (fx+ seg-start 1)) #\.))))
                (let* ((ch (string-ref ref i))
                       (c  (char->integer ch)))
                  (cond
                   ((or (fx< c 32) (fx= c 127)) #f)
                   ((or (char=? ch #\/) (char=? ch #\\))
                    (if (and (fx= (fx- i seg-start) 2)
                             (char=? (string-ref ref seg-start) #\.)
                             (char=? (string-ref ref (fx+ seg-start 1)) #\.))
                      #f
                      (lp (fx+ i 1) (fx+ i 1) non-ws?)))
                   (else
                    (lp (fx+ i 1) seg-start (or non-ws? (not (fx= c 32)))))))))
          #t #f))))))

(def (incremental-witness-validate-diff-request (body : :string))
  (if (fx> (string-length body) +incremental-witness-max-body-bytes+)
    (values #f 413 +inc-err-body-too-large+ #f #f #f)
    (let ((j (tl-parse-json body)))
      (if (not j)
        (values #f 400 +inc-err-invalid-json+ #f #f #f)
        (let* ((lp (rc-opt-string j "left_path" 'invalid))
               (rp (rc-opt-string j "right_path" 'invalid))
               (dt (rc-opt-exact-int j "domain_tag" #f 1 +rc-max-u32+)))
          (if (or (rc-any-invalid? (list lp rp dt))
                  (not (incremental-witness-snapshot-ref-valid? lp))
                  (not (incremental-witness-snapshot-ref-valid? rp)))
            (values #f 400 +inc-err-invalid-param+ #f #f #f)
            (values #t 200 #f lp rp dt)))))))

(def (incremental-witness-route-sealed?) => :boolean
  (and (fx> (string-length +inc-err-body-too-large+) 0)
       (fx> (string-length +inc-err-invalid-json+) 0)
       (fx> (string-length +inc-err-invalid-param+) 0)
       (fx> +incremental-witness-max-path-bytes+ 0)
       (fx> +incremental-witness-max-body-bytes+ 0)))

(def (%inc-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code +incremental-witness-content-type+ (tl-to-json out))))

;; Composable read-only IoC HTTP route: `POST /v1/timelines/diff-snapshots`.
(def (dispatch-policy-incremental-proof-route tl (method : :string) (path : :string) (body : :string)
                                              audit-cache: (audit-cache #f))
  (if (not (incremental-witness-route-match? method path))
    #f
    (let-values (((valid? err-code err-body lp rp dt)
                  (incremental-witness-validate-diff-request body)))
      (if (not valid?)
        (values err-code +incremental-witness-content-type+ err-body)
        (let ((sl (if (string=? lp +incremental-witness-live-sentinel+) tl lp))
              (sr (if (string=? rp +incremental-witness-live-sentinel+) tl rp)))
          (let-values (((ok? code rep)
                        (diff-policy-timeline-snapshots
                          sl sr domain-tag: dt audit-cache: audit-cache)))
            (%inc-json-resp ok? code rep)))))))

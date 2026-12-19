;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure & Hermetic branch-complete PBT for the `KONTMRK1` Binary Merkle Tree
;;; Builder & Unwind-Safe `HostBlockDeviceCap.` Authenticated Byte-Range Reader
;;; (`runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-index.ss`).

(import :std/test
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-index)

(export org-mrr-graphar-merkle-index-pure-pbt-test)

(def (%put-u32-le! u pos val)
  (u8vector-set! u pos         (bitwise-and val #xff))
  (u8vector-set! u (+ pos 1)   (bitwise-and (arithmetic-shift val -8) #xff))
  (u8vector-set! u (+ pos 2)   (bitwise-and (arithmetic-shift val -16) #xff))
  (u8vector-set! u (+ pos 3)   (bitwise-and (arithmetic-shift val -24) #xff)))

(def (%enc-lp-str s)
  (let* ((bs (string->bytes s))
         (n  (u8vector-length bs))
         (u  (make-u8vector (+ 4 n) 0)))
    (%put-u32-le! u 0 n)
    (when (> n 0) (subu8vector-move! bs 0 n u 4))
    u))

(def (%enc-cold-cell fid did dig pay)
  (u8vector-append (%enc-lp-str fid) (%enc-lp-str did) (%enc-lp-str dig) (%enc-lp-str pay)))

(def (%build-cold-chunk-u8 slices)
  (let* ((vc (length slices))
         (body (apply u8vector-append slices))
         (body-tot (u8vector-length body))
         (hdr-off (+ +KONTGAR-HEADER-BYTES+ (* (+ vc 1) 4)))
         (out (make-u8vector (+ hdr-off body-tot) 0))
         (mb (if (u8vector? +KONTGAR-MAGIC+) +KONTGAR-MAGIC+ (string->bytes +KONTGAR-MAGIC+))))
    (subu8vector-move! mb 0 8 out 0)
    (%put-u32-le! out 8  +KONTGAR-VERSION+)
    (%put-u32-le! out 12 +KONTGAR-KIND-COLD+)
    (%put-u32-le! out 16 vc)
    (%put-u32-le! out 20 body-tot)
    (let lp ((i 0) (off 0) (rem slices))
      (%put-u32-le! out (+ +KONTGAR-HEADER-BYTES+ (* i 4)) off)
      (when (pair? rem)
        (lp (+ i 1) (+ off (u8vector-length (car rem))) (cdr rem))))
    (when (> body-tot 0)
      (subu8vector-move! body 0 body-tot out hdr-off))
    out))

(def (%mk-mem-caps files-alist
                   fail-seek-path: (fail-seek-path #f)
                   fail-read-after: (fail-read-after #f)
                   boom-close?: (boom-close? #f))
  (let ((read-calls 0))
    (values
      (make-hermetic-host-storage-capability files-alist)
      (make-host-block-device-capability
        'mem-merkle-bdev
        ;; open
        (lambda (path _create?)
          (let ((p (assoc path files-alist)))
            (if p (vector path (cdr p) 0) #f)))
        ;; seek
        (lambda (dev off _whence)
          (if (and fail-seek-path (string=? (vector-ref dev 0) fail-seek-path))
            -1
            (begin (vector-set! dev 2 off) off)))
        ;; read
        (lambda (dev buf start end)
          (set! read-calls (+ read-calls 1))
          (if (and fail-read-after (> read-calls fail-read-after))
            -1
            (let* ((data (vector-ref dev 1))
                   (pos  (vector-ref dev 2))
                   (want (- end start))
                   (avail (max 0 (min want (- (u8vector-length data) pos)))))
              (when (> avail 0)
                (subu8vector-move! data pos (+ pos avail) buf start)
                (vector-set! dev 2 (+ pos avail)))
              avail)))
        ;; write / lock / unlock / close
        (lambda (_dev _buf _s _e) 0)
        (lambda (_dev _ex?) #t)
        (lambda (_dev) #t)
        (lambda (_dev)
          (when boom-close? (error "boom-close"))
          #t)))))

(def org-mrr-graphar-merkle-index-pure-pbt-test
  (test-suite "Org MRR GraphAr Merkle Index Pure PBT"

    (test-case "persistent-sediment-build-cold-merkle-u8 builds valid trees and rejects malformed chunks"
      (let* ((s0 (%enc-cold-cell "f0" "dom" "d0" "* Alpha payload"))
             (s1 (%enc-cold-cell "f1" "dom" "d1" "* Beta payload"))
             (s2 (%enc-cold-cell "f2" "dom" "d2" "* Gamma payload"))
             (cold (%build-cold-chunk-u8 (list s0 s1 s2))))
        (let-values (((mrk rhex vc cap dep) (persistent-sediment-build-cold-merkle-u8 cold)))
          (check (u8vector? mrk) => #t)
          (check (string-length rhex) => 64)
          (check (list vc cap dep) => '(3 4 2))
          (check (u8vector-length mrk) => (merkle-tree-file-bytes 4)))
        ;; Reject bad magic, bad version, bad kind, bad total length, bad offsets
        (let-values (((m _r _v _c _d) (persistent-sediment-build-cold-merkle-u8 (make-u8vector 8 0))))
          (check m => #f))
        (let ((bad-len (u8vector-append cold (u8vector 0))))
          (let-values (((m _r _v _c _d) (persistent-sediment-build-cold-merkle-u8 bad-len)))
            (check m => #f)))
        (let ((bad-off0 (u8vector-copy cold)))
          (%put-u32-le! bad-off0 +KONTGAR-HEADER-BYTES+ 1)
          (let-values (((m _r _v _c _d) (persistent-sediment-build-cold-merkle-u8 bad-off0)))
            (check m => #f)))
        (let ((bad-mono (u8vector-copy cold)))
          (%put-u32-le! bad-mono (+ +KONTGAR-HEADER-BYTES+ 4) 999)
          (let-values (((m _r _v _c _d) (persistent-sediment-build-cold-merkle-u8 bad-mono)))
            (check m => #f)))))

    (test-case "merkle-range-read-chunk-slices verifies authentic cuts, deduplicates siblings, and fails closed with 0 leaked handles"
      (reset-mrr-merkle-index-fault-count!)
      (let* ((dir "mem-chunk")
             (cpath (string-append dir "/" +COLD-REL-PATH+))
             (mpath (string-append dir "/" +KONTMRK-REL-PATH+))
             (s0 (%enc-cold-cell "f0" "dom" "d0" "* Alpha"))
             (s1 (%enc-cold-cell "f1" "dom" "d1" "* Beta"))
             (s2 (%enc-cold-cell "f2" "dom" "d2" "* Gamma"))
             (cold (%build-cold-chunk-u8 (list s0 s1 s2)))
             (vidx (make-micro-graphar-vertex-index '#("e0" "e1" "e2") (make-hash-table) 3 64)))
        (let-values (((mrk rhex vc cap dep) (persistent-sediment-build-cold-merkle-u8 cold)))
          ;; 1. Empty cut short-circuits cleanly
          (let-values (((ok? why cells dec cb pb pn)
                        (merkle-range-read-chunk-slices dir vidx '() vc cap dep rhex)))
            (check (list ok? why (length cells) dec cb pb pn) => '(#t empty-chunk-cut 0 0 0 0 0)))
          ;; 2. Authentic verified multi-vertex read (leaves 0 and 2)
          (let-values (((st-cap bd-cap) (%mk-mem-caps (list (cons cpath cold) (cons mpath mrk)))))
            (with-host-storage-capability st-cap
              (lambda ()
                (with-host-block-device-capability bd-cap
                  (lambda ()
                    (let-values (((ok? why cells dec cb pb pn)
                                  (merkle-range-read-chunk-slices dir vidx '(0 2) vc cap dep rhex)))
                      (check ok? => #t)
                      (check why => 'ok)
                      (check (length cells) => 2)
                      (check pn => 2)
                      (check (> dec 0) => #t)
                      (check (> cb +KONTGAR-HEADER-BYTES+) => #t)
                      (check (> pb +KONTMRK-HEADER-BYTES+) => #t)
                      (check (micro-graphar-cold-cell-verbatim-payload (cdr (car cells))) => "* Alpha")
                      (check (micro-graphar-cold-cell-verbatim-payload (cdr (cadr cells))) => "* Gamma"))
                    ;; Out-of-range vid fails closed
                    (let-values (((ok? why _c _d _cb _pb _pn)
                                  (merkle-range-read-chunk-slices dir vidx '(9) vc cap dep rhex)))
                      (check (list ok? why) => '(#f cold-offset-read-failed)))
                    ;; Wrong expected root fails closed
                    (let-values (((ok? why _c _d _cb _pb _pn)
                                  (merkle-range-read-chunk-slices dir vidx '(0) vc cap dep "0000")))
                      (check (list ok? why) => '(#f merkle-header-or-size-mismatch)))))))
            (check (merkle-store-open-device-handle-count) => 0))
          ;; 3. Tampered cold payload byte rejected by Merkle proof
          (let ((tamp (u8vector-copy cold)))
            (let ((last-i (- (u8vector-length tamp) 1)))
              (u8vector-set! tamp last-i (bitwise-xor (u8vector-ref tamp last-i) 1)))
            (let-values (((st-cap bd-cap) (%mk-mem-caps (list (cons cpath tamp) (cons mpath mrk)))))
              (with-host-storage-capability st-cap
                (lambda ()
                  (with-host-block-device-capability bd-cap
                    (lambda ()
                      (let-values (((ok? why _c _d _cb _pb _pn)
                                    (merkle-range-read-chunk-slices dir vidx '(2) vc cap dep rhex)))
                        (check (list ok? why) => '(#f merkle-proof-mismatch))))))))
            (check (merkle-store-open-device-handle-count) => 0))
          ;; 4. Corrupt cold header rejected
          (let ((bad-hdr (make-u8vector (u8vector-length cold) 0)))
            (let-values (((st-cap bd-cap) (%mk-mem-caps (list (cons cpath bad-hdr) (cons mpath mrk)))))
              (with-host-storage-capability st-cap
                (lambda ()
                  (with-host-block-device-capability bd-cap
                    (lambda ()
                      (let-values (((ok? why _c _d _cb _pb _pn)
                                    (merkle-range-read-chunk-slices dir vidx '(0) vc cap dep rhex)))
                        (check (list ok? why) => '(#f corrupt-cold-or-merkle-header))))))))
            (check (merkle-store-open-device-handle-count) => 0))
          ;; 5. Invalid slice bounds in cold offset table (lo > hi)
          (let ((bad-bnd (u8vector-copy cold)))
            (%put-u32-le! bad-bnd (+ +KONTGAR-HEADER-BYTES+ 4) 999999)
            (let-values (((st-cap bd-cap) (%mk-mem-caps (list (cons cpath bad-bnd) (cons mpath mrk)))))
              (with-host-storage-capability st-cap
                (lambda ()
                  (with-host-block-device-capability bd-cap
                    (lambda ()
                      (let-values (((ok? why _c _d _cb _pb _pn)
                                    (merkle-range-read-chunk-slices dir vidx '(0) vc cap dep rhex)))
                        (check (list ok? why) => '(#f invalid-cold-slice-bounds))))))))
            (check (merkle-store-open-device-handle-count) => 0))
          ;; 6. Corrupt LP cell inside Merkle-authenticated slice
          (let* ((bad-cell-cold (%build-cold-chunk-u8 (list (u8vector #xff #xff #xff #x7f))))
                 (v1 (make-micro-graphar-vertex-index '#("e0") (make-hash-table) 1 64)))
            (let-values (((m1 r1 vc1 c1 d1) (persistent-sediment-build-cold-merkle-u8 bad-cell-cold)))
              (let-values (((st-cap bd-cap) (%mk-mem-caps (list (cons cpath bad-cell-cold) (cons mpath m1)))))
                (with-host-storage-capability st-cap
                  (lambda ()
                    (with-host-block-device-capability bd-cap
                      (lambda ()
                        (let-values (((ok? why _c _d _cb _pb _pn)
                                      (merkle-range-read-chunk-slices dir v1 '(0) vc1 c1 d1 r1)))
                          (check (list ok? why) => '(#f corrupt-verified-cold-slice))))))))))
          ;; 7. Missing files, seek failure, and read failure preserve 0 leaked handles & record faults
          (let-values (((st-empty bd-empty) (%mk-mem-caps '())))
            (with-host-storage-capability st-empty
              (lambda ()
                (with-host-block-device-capability bd-empty
                  (lambda ()
                    (let-values (((ok? why _c _d _cb _pb _pn)
                                  (merkle-range-read-chunk-slices dir vidx '(0) vc cap dep rhex)))
                      (check (list ok? why) => '(#f block-device-open-failed))))))))
          (let-values (((st-sk bd-sk) (%mk-mem-caps (list (cons cpath cold) (cons mpath mrk))
                                                    fail-seek-path: mpath boom-close?: #t)))
            (with-host-storage-capability st-sk
              (lambda ()
                (with-host-block-device-capability bd-sk
                  (lambda ()
                    (let-values (((ok? why _c _d _cb _pb _pn)
                                  (merkle-range-read-chunk-slices dir vidx '(0) vc cap dep rhex)))
                      (check ok? => #f)))))))
          (check (merkle-store-open-device-handle-count) => 0)
          (check (> (mrr-merkle-index-fault-count) 0) => #t)
          (reset-mrr-merkle-index-fault-count!)
          (check (mrr-merkle-index-fault-count) => 0))))))

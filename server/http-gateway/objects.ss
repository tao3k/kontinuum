;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Portable policy core for Kontinuum's HTTP/SSE gateway (`Server.http-gateway`).
;;; Mirrors the online joint cut-admission law (`ContinuationSchedule.lean`) and
;;; prefix-lineage row packing (`lineage-attention.org`) used by `main.ss` /
;;; `joint-scheduler.ss` in the compiled True-SMP `kontinuum-serve` executable.

(export choose-online-cut-policy
        pack-lineage-items
        executable-binary-name)

(def (choose-online-cut-policy (mode : :string)
                               (has-contract? : :boolean)
                               (arena-blocks : :fixnum)
                               (live-blocks : :fixnum)
                               (active-count : :fixnum))
  => :symbol
  (cond
   ((string=? mode "always-replay") 'replay)
   ((string=? mode "always-keep")   (if has-contract? 'keep 'replay))
   (else
    (let* ((free-slabs (fx- arena-blocks live-blocks))
           (reserve-slabs (fxmax 8 (fx* 2 (fxmax 1 active-count)))))
      (if (and has-contract? (fx>= free-slabs reserve-slabs))
        'keep
        'replay)))))

;;; Group `(item-id . lineage-key)` items by shared physical prefix lineage,
;;; placing largest families contiguously first for Split-8 COW FlashGQA tiles.
(def (pack-lineage-items (items : :list) (enabled? : :boolean))
  => :pair
  (if (or (not enabled?) (null? items) (null? (cdr items)))
    (cons (map car items) 0)
    (let ((groups (make-hash-table))
          (keys '()))
      (for-each
        (lambda (it)
          (let* ((id (car it))
                 (k (cdr it))
                 (cur (hash-get groups k)))
            (if cur
              (hash-put! groups k (cons id cur))
              (begin
                (set! keys (cons k keys))
                (hash-put! groups k (list id))))))
        items)
      (let* ((buckets
              (map (lambda (k)
                     (let ((ms (reverse (hash-ref groups k))))
                       (cons (length ms) ms)))
                   (reverse keys)))
             (sorted
              (let sort-lp ((xs buckets) (acc '()))
                (if (null? xs)
                  acc
                  (let ((item (car xs)))
                    (sort-lp (cdr xs)
                             (let ins ((ys acc))
                               (cond
                                ((null? ys) (list item))
                                ((fx>= (car item) (caar ys)) (cons item ys))
                                (else (cons (car ys) (ins (cdr ys)))))))))))
             (coalesced
              (let count-lp ((bs sorted) (n 0))
                (if (null? bs)
                  n
                  (count-lp (cdr bs)
                            (if (fx> (caar bs) 1) (fx+ n (caar bs)) n)))))
             (packed (apply append (map cdr sorted))))
        (cons packed coalesced)))))

(def (executable-binary-name)
  => :string
  "kontinuum-serve")

;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import :std/iter)

;; Each score interval is addressed to a page in the bound corpus revision.
;; The request owner retains exact tie order for final publication.
(def (page-frontier bound-rev read-rev n k rows)
  (unless (and (equal? bound-rev read-rev) (positive? k) (<= k n)
               (= n (length rows))) (error "unbound or incomplete page frontier"))
  (let (by-id (make-vector n #f))
    (for-each
     (lambda (row)
       (match row
         ([i lo hi]
          (unless (and (fixnum? i) (<= 0 i) (< i n) (not (vector-ref by-id i))
                       (exact-integer? lo) (exact-integer? hi) (<= lo hi))
            (error "duplicate page or invalid bounds" row))
          (vector-set! by-id i row))))
     rows)
    (let* ((ordered (vector->list by-id))
           (kth (list-ref (list-sort > (map cadr ordered)) (- k 1))))
      (map car (filter (lambda (row) (>= (caddr row) kth)) ordered)))))

(def (rejects? thunk) (with-catch (lambda (_) #t) (lambda () (thunk) #f)))
(let (rows '((2 1 2) (1 3 5) (0 5 5)))
  (unless (and (equal? (page-frontier 7 7 3 1 rows) '(0 1))
               (rejects? (lambda () (page-frontier 7 8 3 1 rows)))
               (rejects? (lambda () (page-frontier 7 7 3 1 (cdr rows))))
               (rejects? (lambda () (page-frontier 7 7 2 1 '((0 5 7) (0 3 3)))))
               (rejects? (lambda () (page-frontier 7 7 1 1 '((0 7 5))))))
    (error "page-frontier controls failed")))

(when (member "--worker" (command-line))
  (let (rev (read))
    (displayln "ready")
    (force-output)
    (let loop ()
      (match (read)
        ('stop (void))
        ([seq current n k rows]
         (display seq)
         (for-each (lambda (i) (display " ") (display i)) (page-frontier rev current n k rows))
         (newline) (force-output) (loop))))))

;; A complete edit removes every old version of the changed pages. Numeric
;; workers return exact replacement scores, or #f for a deletion or a proved
;; loser. Each retained row is an (original-id exact-score) pair.
(def (rank-before? a b)
  (or (> (cadr a) (cadr b)) (and (= (cadr a) (cadr b)) (< (car a) (car b)))))

(def (repair-page-prefix k prefix changes)
  (let* ((unchanged (filter (lambda (p) (not (assv (car p) changes))) prefix))
         (fresh (filter (lambda (p) (exact-integer? (cadr p))) changes))
         (ordered (list-sort rank-before? (append unchanged fresh))))
    (if (and (>= (length ordered) k)
             (not (rank-before? (last prefix) (list-ref ordered (- k 1)))))
      (take ordered k)
      #f)))

(let (rows '((2 10) (1 8) (3 8)))
  (unless (and (equal? (repair-page-prefix 2 rows '((2 #f))) '((1 8) (3 8)))
               (not (repair-page-prefix 2 (take rows 2) '((2 #f))))
               (not (repair-page-prefix 2 (take rows 2) '((2 8))))
               (equal? (repair-page-prefix 2 rows '((4 12))) '((4 12) (2 10))))
    (error "revision prefix control failed")))

(when (member "--revision-worker" (command-line))
  (displayln "ready") (force-output)
  (let loop ()
    (match (read)
      ('stop (void))
      ([seq k prefix changes]
       (let (result (repair-page-prefix k prefix changes))
         (display seq)
         (if result
           (for-each (lambda (p) (display " ") (display (car p)) (display " ") (display (cadr p))) result)
           (display " scan"))
         (newline) (force-output) (loop))))))

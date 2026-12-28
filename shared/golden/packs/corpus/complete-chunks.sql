INSERT INTO content_chunks
  SELECT id * 1000 + 1, id, 1, 0, length(content) FROM content_units
  WHERE id NOT IN (SELECT content_unit_id FROM content_chunks);

-- A 384-byte vector per chunk (the real model's width), made of the chunk id
-- as four big-endian bytes repeated 96 times. Any vector that lands on the
-- wrong chunk is visible at a glance in a hex dump.
INSERT INTO chunk_embeddings
  SELECT id, unhex(replace(printf('%96s', ''), ' ', printf('%08X', id)))
  FROM content_chunks WHERE id NOT IN (SELECT chunk_id FROM chunk_embeddings);

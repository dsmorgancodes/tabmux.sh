-- When an email was last started, so one that was cut off is sent again.
ALTER TABLE orders ADD COLUMN emailing_at INTEGER;

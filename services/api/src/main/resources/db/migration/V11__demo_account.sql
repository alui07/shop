SET LOCAL lock_timeout = '5s';

-- client_address is nullable so that it can be cleared long before a failing clean-up would let the row go.
CREATE TABLE demo_account (
    subject        text PRIMARY KEY CHECK (subject LIKE 'demo-%'),
    client_address text,
    created_at     timestamptz NOT NULL,
    ends_at        timestamptz NOT NULL CHECK (ends_at > created_at)
);

CREATE INDEX demo_account_ends_idx ON demo_account (ends_at);
CREATE INDEX demo_account_address_idx ON demo_account (client_address, created_at);

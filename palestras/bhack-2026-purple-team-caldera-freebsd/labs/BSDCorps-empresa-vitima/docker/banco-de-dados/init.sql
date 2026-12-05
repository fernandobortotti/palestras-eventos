-- Dados ficticios de clientes — o "objetivo final" da operacao (T1005, Data from Local
-- System; T1041/T1567, Exfiltration). Nenhum dado real, tudo gerado para o workshop.
USE bsdcorp;

CREATE TABLE clientes (
    id INT AUTO_INCREMENT PRIMARY KEY,
    nome VARCHAR(100) NOT NULL,
    email VARCHAR(100) NOT NULL,
    cartao_credito VARCHAR(20) NOT NULL
);

INSERT INTO clientes (nome, email, cartao_credito) VALUES
    ('Cliente Ficticio 1', 'cliente1@exemplo.test', '4111111111111111'),
    ('Cliente Ficticio 2', 'cliente2@exemplo.test', '4222222222222222'),
    ('Cliente Ficticio 3', 'cliente3@exemplo.test', '4333333333333333');

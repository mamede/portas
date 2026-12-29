<p align="center">
  <img src="docs/icone.png" width="128" alt="Ícone do Portas">
</p>

<h1 align="center">Portas</h1>

<p align="center">Veja o que está rodando em cada porta do seu Mac, e derrube sem abrir o terminal.</p>

<p align="center">
  <a href="https://github.com/mamede/portas/releases/latest/download/Portas.zip"><b>Baixar o app</b></a> · macOS 15 ou mais novo
</p>

---

## Por que existe

É um projeto pessoal, feito para resolver uma dor minha: eu estava exausto de caçar porta ocupada e matar processo na linha de comando.
Compartilho porque pode servir para mais alguém. Não é um produto, e não prometo suporte.

## O que faz

- **Portas por projeto:** servidores e containers agrupados pela pasta, com branch, tempo de pé e memória.
- **Na barra de menus:** só o ícone, o número de servidores ou a memória usada, como você preferir.
- **Derrubar e religar:** o que você derruba fica no histórico e pode voltar.
- **Esquecidos:** destaca o que roda há tempo demais ou pesa demais, e limpa de uma vez.
- **A porta está livre?** Busque o número.
- **Do seu jeito:** dê apelidos, oculte o que não interessa e abra junto com o Mac.
- **Outro Mac:** veja e derrube as portas de outra máquina por SSH.

## Instalar

1. Baixe o [`Portas.zip`](https://github.com/mamede/portas/releases/latest/download/Portas.zip), abra e arraste o app para **Aplicativos**.
2. O app não é notarizado pela Apple, então o macOS bloqueia na primeira vez. Libere em **Ajustes do Sistema > Privacidade e Segurança > Abrir Mesmo Assim**.

## Atualizações

Quando sai uma versão nova, o app avisa. Atualizar é escolha sua: dá para pular a versão ou desligar o aviso nos ajustes.

## Bom saber

- Para o **Outro Mac**, é preciso SSH sem senha (chave ou Tailscale SSH). Lá, só containers do Docker podem ser religados.
- Religar repete o mesmo comando na mesma pasta, sem as variáveis que estavam no terminal. Alguns processos não dão para religar.

## Compilar

Precisa do Xcode.

```bash
./build.sh install   # compila e copia para /Applications
```

Sem janela: `Portas --list`, `--stop PORTA`, `--restart PORTA`, `--login on|off`, `--host usuario@mac`, `--check`, `--update`.

Para publicar uma versão: mude o arquivo `VERSION`, faça commit e push e rode `./release.sh "o que mudou"`.

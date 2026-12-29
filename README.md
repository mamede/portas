# Portas

App de barra de menus para ver e derrubar o que está ouvindo em cada porta.

```bash
./build.sh install   # compila e copia para /Applications
```

Sem janela: `Portas --list`, `--stop PORTA`, `--restart PORTA`, `--login on|off`, `--host usuario@mac`.

## Instalar

Baixe o `Portas.zip` da última [release](https://github.com/mamede/portas/releases/latest) e arraste o app para Aplicativos.
O app não é notarizado pela Apple: na primeira vez, libere em Ajustes do Sistema > Privacidade e Segurança > "Abrir Mesmo Assim".
Precisa de macOS 15 ou mais novo.

## Versões

O app avisa quando há versão nova; atualizar é escolha de quem usa. Para publicar: mude `VERSION`, faça commit e push e rode
`./release.sh "o que mudou"`.

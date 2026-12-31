<p align="center"><img src="docs/banner.svg" alt="Plano: suas janelas no lugar" width="100%"></p>

<p align="center"><a href="https://github.com/Douglock/plano/releases/latest/download/Plano.dmg"><b>Baixar</b></a> · <a href="https://plano.theds.com.br/">Site</a> · <a href="README.md">English</a></p>

O Plano é um organizador de janelas que fica na barra de menus do Mac. Ele arruma as janelas abertas com um atalho e guarda grupos de janelas, para um projeto inteiro voltar de uma vez.

## Instalar

**[Baixar o Plano.dmg](https://github.com/Douglock/plano/releases/latest/download/Plano.dmg)** (macOS 14 ou posterior, Apple Silicon e Intel)

1. Abra o DMG, arraste o Plano para Aplicativos e abra.
2. O macOS avisa que não pôde verificar o app. Feche o aviso.
3. Abra **Ajustes do Sistema → Privacidade e Segurança**, role até o fim e clique em **Abrir Mesmo Assim**. Isso só acontece uma vez.
4. Permita que o Plano controle as janelas quando ele pedir.

O aviso aparece porque o Plano não é autenticado pela Apple, o que exige uma conta paga de desenvolvedor. O código está todo aqui, se você preferir conferir ou compilar. O Plano avisa quando há versão nova e instala quando você mandar. Se você usa a 0.9.3 ou anterior, baixe o DMG mais uma vez, encerre o Plano, troque o app e libere de novo o passo 4. O Plano só usa a internet para isso: uma vez por dia, pergunta a plano.theds.com.br qual é a versão mais recente. Dá para desligar em **Configurações → Geral**.

### Compilar você mesmo

São necessárias as ferramentas de desenvolvimento da Apple (`xcode-select --install`).

```sh
git clone https://github.com/Douglock/plano.git
cd plano
make dmg
```

O resultado fica em `build/Plano.dmg`. Para manter a permissão entre compilações, assine sempre com o mesmo certificado:

```sh
PLANO_SIGN_IDENTITY="Apple Development: Seu Nome" make dmg
```

## Uso

1. Abra `Plano.app` em **Aplicativos**.
2. Clique em **Abrir Ajustes**. No macOS 27.3, adicione o Plano em **Privacidade e Segurança → Ignorar Proteção do Sistema e dos Apps**. Se houver a opção de escolher apps específicos, selecione os apps que quer organizar. Nas versões anteriores, use **Acessibilidade**. O guia percebe sozinho quando você liberar.
3. Use **Control + Option + P** ou o ícone do Plano na barra de menus. Digite o nome de um espaço, pressione Return, selecione as janelas e clique em **Criar espaço**. O atalho atual aparece no menu.
4. Clique em um espaço no menu do Plano ou escolha um espaço na paleta e pressione Return. O Plano tenta trazer janelas abertas de outra Mesa quando o macOS permite mover o grupo inteiro do app e o grupo faz parte do espaço salvo. Tab alterna entre layouts compatíveis com as janelas e o monitor. Use **Mostrar todas as janelas** na barra de menus para trazer de volta as janelas ocultas ou deslocadas pelo Plano.

Ative **Mosaico automático** no menu para distribuir as janelas visíveis em cada monitor. A grade se adapta quando você abre, fecha, minimiza ou traz uma janela de volta. Arraste pela barra de título para ver a prévia do destino e das janelas que vão abrir espaço. Arraste para o terço de baixo da tela para ver o encaixe em uma faixa mais baixa, com as outras janelas em cima. Solte para reorganizar o mosaico. Arraste uma borda interna e solte para repartir o espaço entre as vizinhas. Desmarque a opção para parar e manter a disposição atual.

Com o mosaico automático ligado, foque uma janela e use **Layouts rápidos → Deixar esta janela fora do mosaico**. Para voltar, use **Incluir esta janela no mosaico**. A escolha vale durante a sessão do Plano.

Pressione **Control + Option + 0** para ligar a **Faixa de janelas**. As janelas ficam lado a lado numa faixa que pode ser mais larga que o monitor: a nova abre ao lado da atual e a faixa rola em vez de espremer as outras. Quando as janelas não chegam às bordas, elas crescem até preencher a tela. Ande por ela com **Control + Option + ← e →**, com três dedos para o lado no trackpad ou com a roda lateral do mouse. Com **Option**, dois dedos ou a roda comum também servem. Enquanto a faixa anda, uma fileira de ícones aparece embaixo: passe o mouse para ver o nome da janela e clique para ir até ela ou arraste o ícone para mudar a janela de lugar. Cada app abre na última largura que você deu a ele. **Control + Option + R** troca a largura, **S** empilha, **T** mostra a pilha em abas e **L** solta a janela da faixa. Os desenhos do menu montam a faixa de uma vez. Arraste uma janela pelo título e solte ao lado, em cima ou embaixo de outra: uma marca mostra onde ela vai ficar. Todos os atalhos mudam em **Configurações → Atalhos**. Ao desligar, cada janela volta para onde estava. O Organizador Visual do macOS põe cada janela nova num palco separado, então o Plano pergunta se pode pausá-lo enquanto a faixa estiver ligada.

Pressione **Control + Option + O** (ou **Organizar mesa** no menu) para organizar as janelas visíveis com o layout padrão. Em **Configurações**, escolha o padrão para 2 janelas, 3 janelas e 4 ou mais. Se o padrão não couber no monitor, o Plano usa o primeiro layout que cabe.

Na paleta, digite o nome de uma janela ou de um app e pressione Return para ir até ela, mesmo minimizada, oculta ou fora da vista na faixa.

Na paleta, **Mesa atual** mostra um ícone por janela. Clique num ícone, ou use **Option + 1 a 9**, para deixar a janela fora do layout ou incluí-la de volta. Com mais de 12 janelas, a seleção volta a ser um menu.

Em **Layouts rápidos**, no menu do Plano, escolha um layout para as janelas visíveis do monitor sob o cursor. As mesmas sugestões ficam em **Mesa atual** na paleta do Plano. Use o seletor de janelas para montar uma combinação. Se todas não couberem, **Sugerir combinação** seleciona um grupo menor. Use **Em cima e embaixo** para dispor as janelas em linhas que ocupam a largura do monitor. Passe o mouse sobre um layout para ver a posição de cada app na miniatura e clique para aplicar. **Desfazer organização** no menu ou **⌘Z** na paleta recupera as posições anteriores de um ajuste rápido ou arraste. Ao criar um espaço com três janelas, o Plano sugere **Principal à esquerda**. Use **Largura** e **Altura** para ajustar a janela principal e dividir as duas da direita.

O Plano abre no idioma do Mac. Em **Configurações → Idioma**, escolha **Português (Brasil)** ou **English**. O Plano reabre após confirmar. Marque **Abrir o Plano ao iniciar a sessão** para ele estar pronto depois de reiniciar o Mac. Em **Configurações**, escolha **Só barra de menus** ou **Barra de menus e Dock** e ajuste os atalhos da paleta e de organizar a mesa: clique no atalho e pressione a nova combinação. Um toque rápido no atalho abre a busca e Return confirma. Para ir mais rápido, segure Control + Option, pressione P, use as setas e solte Control ou Option para abrir o espaço.

Os itens de diagnóstico aparecem em **Ferramentas** ao abrir o menu do Plano com a tecla Option pressionada. **Testar janelas** (ou **⌘T** na paleta) abre o seletor sem criar um espaço. Selecione até quatro janelas comuns e clique em **Testar e restaurar**. O Plano aplica o layout, relê as posições e dimensões pelo macOS e depois restaura as posições registradas. O resultado fica no menu da barra de menus. O Plano preserva o registro de recuperação se uma janela precisar de nova tentativa.

Os espaços ficam em `~/Library/Application Support/Plano/rooms.json`. O histórico local de recuperação fica ao lado do arquivo de espaços. Os logs locais podem conter nomes e títulos de janelas.

## Apoie o Plano

O Plano é grátis. Se ele poupa o seu tempo, você pode apoiar o desenvolvimento com qualquer valor.

- [Pix ou cartão, em reais](https://donate.stripe.com/8x2eVc82S85N3B92Ax9Ve03)
- [Cartão, Apple Pay ou Google Pay, em dólar](https://donate.stripe.com/fZufZg2Iydq73B9a2Z9Ve04)

Também dá para ajudar de graça: deixe uma estrela, conte para alguém ou [relate um problema](https://github.com/Douglock/plano/issues/new/choose).

<p align="center">
  <a href="https://donate.stripe.com/8x2eVc82S85N3B92Ax9Ve03"><img src="https://img.shields.io/badge/Apoiar_com_Pix-7c5cd6?style=for-the-badge&logo=stripe&logoColor=white" alt="Apoiar com Pix"></a>
  <a href="https://x.com/dougsanx"><img src="https://img.shields.io/badge/Seguir_no_X-000000?style=for-the-badge&logo=x&logoColor=white" alt="Seguir no X"></a>
  <a href="https://www.instagram.com/dougsan/"><img src="https://img.shields.io/badge/Seguir_no_Instagram-E4405F?style=for-the-badge&logo=instagram&logoColor=white" alt="Seguir no Instagram"></a>
</p>

## Créditos

O Plano nasceu do [Rooms](https://github.com/saragordic/rooms), de Sara Gordić, e inclui o [Sparkle](https://sparkle-project.org). Os avisos completos estão em [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Feito no Brasil por [Doug San](https://github.com/Douglock), que também é o criador da [THEDS](https://theds.com.br/). Distribuído sob a [licença MIT](LICENSE).

# Interagir avec une personne sans passer par le chat (proposition)

État : proposition du 2026-12-26. Rien n'est codé. « Personne » veut dire : joueur, PNJ, ou citoyen de la foule de fond.

Repères : **[vérifié]** = lu dans le code ce jour-là (branche `feat/crowd-prototype`), pas essayé en jeu.
**[proposé]** = à faire. **[absent]** = dépend d'une fonction que le jeu n'a pas.
Les chemins partent de `DyingStar/`, sauf `npc/…` (`services/npc/`) et `horizonserver/…`.

## 0. Décisions de l'utilisateur (2026-12-26)

Elles passent avant le reste du document, qui n'est pas encore réécrit.

- **But : immersif, pour un MMO.**
- **Texte libre et choix prédéfinis, les deux.** On peut toujours écrire ce qu'on veut à un PNJ ; les choix s'y ajoutent.
- **Des sous-titres mieux intégrés** que le texte actuel sur la tête du PNJ. Forme exacte à dessiner.
- **Deux portées, sans commande** (2026-12-27) : la ligne ouverte en visant quelqu'un **parle** (8 m, à cette personne) ;
  le chat de gauche, onglet « Crier », **crie** (25 m, à personne en particulier). Un PNJ répond à un cri dans les 10 m ;
  plus loin, il l'a seulement entendu. Horizon : canal 4 (`shout`), à déployer avec le serveur de jeu.
- Pas de chuchotement, et **jamais de commande `/…` dans le chat** pour agir. Si des
  modes de voix reviennent, il faudra une autre solution.
- **S'en mêler** (question 2) : non au début.
- **Joueur abordé** (3) : pas d'acceptation, un signe discret ; « ne pas déranger » et un blocage qui coupe texte et voix.
- **PNJ ou joueur** (4) : aucune étiquette ; seule la roue d'actions le révèle.
- **Argent** (5) : plus tard, entre joueurs, avec confirmation.
- **Muet** (6) : la sanction coupe aussi la parole de proximité.
- **Citoyens qui parlent en même temps** (7) : 6 par serveur pour commencer, puis mesurer.
- **Saluer** (8) : voir « Geste de salut » plus bas.
- **Noms inconnus** tant que la personne ne s'est pas présentée, pour les PNJ, les citoyens et les
  joueurs. Aucun nom au-dessus des têtes : une fois donné, il se lit dans les sous-titres et l'invite « Parler à … ».

La parole a son propre canal réseau (zone 3 de `player_def.json`, 10 m : la voix et un pas), des deux côtés (jeu et Horizon).
C'est lui seul qui borne la portée ; il était à 200 m, avec la position.

**Geste de salut** (essayé en image le 2026-12-26, pas en jeu). Aucun des 254 clips ne s'appelle « saluer », mais dans
`Idle_Rail_Call` le bras droit salue ; le corps y est penché sur une rambarde. Les rotations du bras droit (épaule, bras,
avant-bras, main : 4 os) posées sur `Idle` ou `Sitting_Idle` donnent un salut correct, debout et assis, en 2,5 s. **Écrit le
2026-12-27** (`gesture_clips.gd`, debout seulement) : emote `wave` dans la roue, et les PNJ la font avec leur premier bonjour. Les emotes `yes` et `no` existent déjà pour répondre.

**Lot 1 écrit le 2026-12-26** (tests unitaires seulement, pas encore essayé en jeu) : viser quelqu'un à 8 m et appuyer sur
« action » ouvre la saisie « À : lui » ; `conversation_to` ; canal de parole à 10 m ; le PNJ non visé se tait ; le PNJ visé s'arrête et se tourne avant le modèle ; une longue
réplique de PNJ est dite en plusieurs lignes ; la langue du joueur arrive aux PNJ distants ; `say_rejected` arrive au joueur.

**Sous-titres écrits le 2026-12-27** (`ui/direct_chat/subtitles.gd`, `subtitle_queue.gd`) : en bas de l'écran, le nom puis la
phrase, affichée le temps de la lire. Ce qu'on nous dit est net ; ce qu'on entend à côté est plus petit et estompé ; une flèche
indique une personne hors de vue. Au-dessus de la tête ne reste qu'un « … ». Le chat garde tout, mais
ne montre la parole de proximité que quand on l'ouvre.

**Ligne de réponse** (`ui/direct_chat/talk_line.gd`, essayée en jeu le 2026-12-27) : « action » sur quelqu'un ouvre « À lui »
sous les sous-titres, sans ouvrir le chat ni libérer la souris. Entrée dit, Échap laisse ; une phrase refusée reste à corriger,
la raison dessous. Un « … » attend la réponse d'un PNJ (10 s au plus). Sa bouche suit les syllabes du texte
(`speech_babble.gd`) et on l'entend baragouiner (`babble_voice.gd`) : une voix de femme (`f01`) et une d'homme (`m02`)
prises sur Freesound (CC0 et CC BY), découpées et mises au même niveau ; une hauteur fixe par personne.

**Le voisin entend** (demandé le 2026-12-26) : le destinataire vient de la visée, jamais du texte. Un PNJ à portée de voix
retient 3 min les dernières phrases dites à d'autres (4 au plus), sans appeler le modèle ni répondre, et ne vient pas saluer
quelqu'un en pleine discussion. Si on lui parle ensuite, il sait ce qui s'est dit. Remplace « ne répond pas » du §8.

**Secrets d'un autre joueur** : en jeu, un PNJ ne relit que les souvenirs de celui qui lui parle (`store.rs`, `recall`) ; seul
le banc lui donne ceux d'un autre.

## 1. En bref

On vise quelqu'un, on appuie sur la touche action, et on est **face à face** avec cette personne. Ce qu'on dit ensuite lui
est adressé. Un petit panneau en bas de l'écran montre l'échange, des réponses toutes faites quand il y en a, et une ligne
de texte libre. Garder la touche appuyée ouvre la roue des actions (saluer, inviter, message…).
Le chat reste pour parler à la cantonade, au groupe, et pour relire.

Le premier changement utile est petit : **dire au serveur à qui on parle**. Aujourd'hui personne ne le sait.

## 2. Constat

### Parler [vérifié]

| Fait | Où |
|---|---|
| Une réplique part du canal SAY : action `dialog` avec `text` et `lang`, sans destinataire | `ui/direct_chat/direct_chat.gd:349`, `:363` |
| Les PNJ envoient déjà un `to` ; le serveur de jeu ne le lit pas | `npc/src/gateway/act.rs:123`, `scenes/player/player_server.gd:1006` |
| Le PNJ retient toute réplique récente à moins de 15 m, sans savoir à qui elle s'adresse | `npc/src/llm/perception.rs:19`, `npc/src/actions/llm_turn.rs:289` |
| Donc plusieurs PNJ proches peuvent chacun faire interpréter la même phrase par le modèle, et y répondre | même fonction, et `screen`, `llm_turn.rs:395` |
| Le PNJ se tourne vers celui qui parle, mais **après** l'interprétation par le modèle | `llm_turn.rs:1326` puis `:1337` |
| Une ligne reste 4 s ; la suivante attend son tour **avant d'être envoyée**. Deux phrases rapprochées d'un joueur : la 2e arrive jusqu'à 4 s plus tard | `player_server.gd:41`, `:3671` |
| La bulle fait 15 px, en vert, et disparaît au-delà de 25 m | `scenes/player/player_client.gd:2738`, `:35` |
| `conversation` est diffusée à 200 m, et le journal du chat l'écrit sans regarder la distance | `items_def/player_def.json`, `player_client.gd:2989` |

### Trois défauts trouvés en route [vérifié par lecture]

1. **Longueurs incohérentes.** Le jeu refuse plus de 120 caractères (`scenes/player/say_message.gd:12`). Le modèle a droit à
   140 par défaut (`npc/src/llm/mod.rs:591`), la gateway à 300 (`act.rs:10`), un dialogue écrit à 400
   (`npc/src/dialogue/mod.rs:24`). Une réplique de PNJ trop longue est donc refusée par le jeu.
2. **Refus muet.** Le motif part dans `say_rejected`, qui n'est pas dans `player_def.json`. Horizon saute les propriétés non
   déclarées (`horizonserver/ds_genericprops/src/genericprops.rs:66`). Le code du client PNJ ne lit pas non plus cette propriété.
3. **Personne couchée ou assise.** Couché, la touche action sert à se lever ou à utiliser ce qui est à portée du lit
   (`player_client.gd:1826`). Assis dans un véhicule, elle est aussi prise plus tôt (`:1778`). On ne peut donc pas aborder
   quelqu'un depuis ces positions. Cela n'explique pas l'essai où un joueur couché n'a pas eu de réponse : sa cause
   reste à établir.

### Viser et agir [vérifié]

- Viser un citoyen existe et marche par calcul, sans collision (`crowd_pick.gd`, `village_crowd.gd:131`), à 3,2 m côté client
  et 4,5 m côté serveur (`crowd_talk.gd`, `server/crowd_borrow_server.gd:22`). C'est **éteint par défaut** (`DS_CROWD_TALK=1`).
- Le rayon d'interaction du joueur ne voit que des zones d'interaction (`scenes/player/player.tscn:77`, masque 32). Il ne
  touche ni joueur ni PNJ : il n'y a **aucune invite** sur eux.
- La roue radiale gère souris, manette et sous-menus (`scenes/ui/radial_menu.gd`). Elle sert aux emotes et au spawn.
- Emotes jouables par un PNJ : `yes`, `no`, `surprise`, `celebration`, `crying`, `rage`, `dance`, `drink` (`act.rs:15`).
  Il n'y a pas de geste « saluer de la main » dans `scenes/props/emote_catalog.gd` **[absent]**.
- Entre joueurs, tout ceci existe mais seulement dans les panneaux du DataPad, pas face à la personne : contact, message
  privé, invitation au groupe, blocage, signalement, virement (`scenes/globals/player_services.gd:211`, `:287`, `:325`, `:343`, `:675`).
- La voix entre joueurs est déjà placée dans l'espace (`scenes/audio/livekit.gd:357`).
- Un joueur bloqué n'est filtré ni dans le canal SAY ni dans la voix : la liste n'est lue que par le panneau des contacts.

## 3. Principes

1. **Une seule entrée** : la personne sous le viseur, une touche, la même invite. C'est déjà la demande de `docs/CROWD.md`.
2. **Le destinataire est explicite.** On ne demande pas à un petit modèle de deviner ce que le joueur a montré du regard.
3. **On voit tout de suite qu'on est entendu**, avant toute réponse et sans modèle.
4. **On n'est jamais enfermé.** Pas d'écran plein, pas de caméra imposée, on marche et on s'en va quand on veut.
5. **Le serveur Godot décide** : portée, vue, disponibilité. Le client propose.
6. **La gateway relaie et borne.** Elle ne choisit pas les réponses et ne garde rien. Le cerveau reste dans le client PNJ.
7. **Rien par image sur le réseau.** Un message quand quelque chose change, jamais une position de regard en continu.
8. **Pas de gameplay inventé.** Une action absente du jeu n'apparaît pas, même grisée.

## 4. L'expérience proposée

### 4.1 Viser

À moins de 3,2 m, la personne la plus proche du viseur est retenue. Son nom s'éclaire et l'invite habituelle apparaît.

```
                         Karl Weber
                             o
                            /|\
                            / \
                             +──────────┐
                                        │ [F] Parler           │
                                        │ [F] maintenu : plus… │
```

- Même place et même mot pour tous. Un citoyen encore anonyme s'appelle « Habitant », puis prend son nom une fois abordé.
- S'il est déjà en conversation : « [F] Se joindre ». S'il ne peut pas : la raison, comme aujourd'hui (`HUD_TALK_*`).
- Une console, une portière, un siège ou un objet sous le viseur **passent avant**, dans l'ordre actuel du code.
- Couché ou assis : si une personne est visée, la touche l'aborde ; sinon elle fait ce qu'elle fait aujourd'hui.

### 4.2 Aborder

Appui court. Tout de suite, sur notre écran : le panneau s'ouvre avec le nom. Puis le serveur vérifie et répond.

- **PNJ ou citoyen** : il s'arrête, se tourne vers nous et dit une ligne d'accueil. Les lignes `greeting` existent
  (`npc/docs/NPC_DIALOGUES.md`), elles ne coûtent pas de modèle.
- **Joueur** : il voit une ligne discrète, « Léa s'adresse à toi ». Rien ne s'ouvre chez lui, rien ne lui prend la main.

### 4.3 Parler

```
        Karl Weber                                    (…)  ← il a entendu, il réfléchit
            o
 ┌─ Karl Weber ───────────────────────────────────────────────┐
 │ Karl : Salut. Tu viens pour le dépôt ?                     │
 │ Toi  : Où est le garage ?                        entendu ✓ │
 │                                                            │
 │  1  Oui, j'ai une livraison.                               │
 │  2  Non, je passais.                                       │
 │  3  Au revoir.                                             │
 │  [Entrée] Écrire…            [F maintenu] Actions   [Échap]│
 └────────────────────────────────────────────────────────────┘
```

- Le panneau garde les dernières lignes : on n'a plus à lire une bulle en 4 s. Les bulles restent, pour les autres.
- **Échap** ferme le panneau sans ouvrir le menu pause. Il faut que le panneau prenne la touche avant lui.
- La voix marche comme aujourd'hui entre joueurs. Un PNJ n'entend pas la voix ; le panneau le dit si on parle au micro.

**Montrer que la personne a entendu.** Le modèle répond en 0,3 à 0,8 s, parfois en plusieurs secondes.

| Moment | Ce qu'on voit | Qui décide |
|---|---|---|
| Tout de suite | Notre ligne dans le panneau | client Godot |
| Dès l'accord du serveur | « entendu ✓ » | serveur Godot |
| Dès que le client PNJ reçoit la ligne | Le PNJ nous regarde, « … » sur sa tête | client PNJ, par du code, **avant** le modèle |
| Réponse | La ligne, et un geste s'il y en a un | dialogue écrit ou modèle |
| Rien après 8 s (à régler) | Une ligne `busy` écrite, sinon « Karl ne répond pas » | client PNJ, sinon client Godot |

« entendu ✓ » et « … » sont deux signaux distincts : si le client PNJ est éteint, on a le premier et jamais le second.

### 4.4 Agir

Touche maintenue : la roue radiale existante, remplie selon la personne.

```
                    Saluer
          Bloquer ╱        ╲ Inviter au groupe
                 │   Léa    │
         Signaler ╲        ╱ Ajouter en contact
                    Message
```

| Action | Joueur | PNJ | Citoyen | État |
|---|---|---|---|---|
| Parler, écouter | oui | oui | oui | existe, à relier |
| Gestes (oui, non, surprise…) | oui | oui | oui | existe |
| Saluer de la main | oui | oui | oui | animation **[absent]** ; un « oui » de la tête en attendant |
| Ajouter en contact, inviter au groupe | oui | non | non | API existante, à relier |
| Message privé | si déjà contacts | non | non | existe ; `chatauth` exige l'amitié |
| Bloquer, signaler | oui | non | non | existe ; signaler un PNJ **[absent]** (cibles : joueur, corporation) |
| Donner de l'argent | plus tard | non | non | virement existant ; confirmation obligatoire |
| Suis-moi | non | si le PNJ en a l'outil | non | existe côté client PNJ |
| Donner ou échanger un objet de la main à la main | — | — | — | **[absent]** : je n'ai trouvé que le marché |
| Prendre une mission auprès d'un PNJ | — | — | — | **[absent]** : lien PNJ–mission non défini (`NPC_LLM_ACTIONS.md` §5.3) |

L'identifiant de joueur d'Horizon est le `sub` du compte (`horizonserver/ds_player_authentication/src/handlers/authentication.rs:234`),
le même que dans les services **[vérifié]**. Viser quelqu'un suffit donc pour l'inviter, sans recherche par nom.
Exception : un Horizon local sans jeton.

### 4.5 Quitter

S'éloigner suffit. Aussi : Échap, « Au revoir », ou la sirène de tempête. Le PNJ reprend sa vie.
Je garde les délais des citoyens pour tous : 14 m, et 90 s sans parole (`crowd_borrow_server.gd:24`, `crowd_borrows.gd`).
Le panneau se replie dès qu'on dépasse 5 m et revient si on revient.

## 5. Un système, trois sortes de personnes

Un module client répond à « qui est sous le viseur ? » avec `{ sorte, identifiant, nom, distance }`. Le reste de l'écran
ne connaît que cela. La méthode de `CrowdPick` (distance au rayon) sert aussi aux joueurs et aux PNJ, sans collision nouvelle.

| | Joueur | PNJ | Citoyen |
|---|---|---|---|
| Objet réseau | oui | oui | non, un parleur est prêté |
| Aborder | prévient | le PNJ s'arrête et accueille | emprunt (`crowd_talk`), puis comme un PNJ |
| Réponses proposées | non | oui, si écrites | non au début |
| Qui répond | lui | dialogue écrit, sinon modèle | modèle, sans souvenirs |
| Refus possible | ne pas déranger, bloqué | occupé, en trajet | aucun parleur libre, s'en va, tempête |
| Limite | aucune | une réponse à la fois | nombre de parleurs par serveur |

Le joueur ne doit pas deviner la sorte de personne avant de l'aborder. La roue, elle, la révèle : c'est à accepter (§13, question 4).

**Citoyens.** Restent à faire : le nom (le parleur affiche encore le sien, `docs/CROWD.md`) et l'orientation du corps.
Le nom est tiré dans le client PNJ (`npc/src/client/citizen.rs`). Il doit donc remonter au jeu, accepté seulement pendant un prêt.

## 6. Réponses proposées et texte libre

Les deux, toujours. Les réponses proposées rendent le jeu jouable à la manette, en VR et sans bien écrire. Le texte libre
garde l'intérêt du modèle.

- **D'où viennent les réponses** : des dialogues écrits. Un choix a aujourd'hui des mots et une intention
  (`npc/src/dialogue/mod.rs:133`), mais pas de texte à montrer. Ajouter un champ facultatif `label`, traduit à froid comme le
  reste. Sans `label`, le choix n'est pas montré et marche comme avant.
- **Choisir une réponse** la fait dire par notre personnage, et envoie aussi son numéro. Le PNJ prend la bonne branche sans modèle.
- **Le modèle n'écrit pas de réponses proposées** au début : plus lent, et il proposerait des choses que le jeu ne fait pas.
- Hors dialogue écrit, seule reste « Au revoir », plus les actions que le PNJ sait vraiment faire.
- Les conditions sont vérifiées à nouveau côté client PNJ quand la réponse revient. Argent et amitié restent gardés par du code.
- Quatre réponses au plus, 60 caractères chacune.

## 7. Gestes et regard

- **Regard** : pendant un face à face, chaque client tourne la tête des deux personnes l'une vers l'autre, calculé sur
  place à partir de « qui parle à qui ». Rien de plus sur le réseau. `crowd_glance.gd` fait déjà ce mouvement pour les citoyens.
- **Corps du PNJ** : `npc_face_position` existe. L'envoyer avant l'appel au modèle, et non après.
- **Gestes automatiques** : tête qui dit oui ou non avec la réponse. Une emote de corps au plus par réplique.
- Le corps du joueur n'est **jamais** tourné à sa place.
- À vérifier en jeu : la doc PNJ dit ignorer si l'emote d'un PNJ est vue par les autres joueurs.

## 8. À plusieurs

- Le **cercle** est l'ensemble des gens reliés par « parle à ». Il se déduit, il n'y a pas d'objet « salon » à gérer.
- Par défaut on parle à la personne visée. Une bascule « à tous » dans le panneau parle au cercle.
- Un PNJ adressé répond. Un PNJ qui entend une phrase adressée à un autre **ne répond pas et n'appelle pas le modèle**.
- Deux joueurs, un PNJ : il répond à l'un et fait patienter l'autre. C'est déjà codé (`llm_turn.rs:687`). Le panneau
  affiche « Karl parle avec Léa ».
- Un citoyen déjà emprunté accepte un second joueur : déjà prévu par `CrowdBorrows`.
- Les paroles restent publiques pour ceux qui sont proches. Le privé, c'est le message privé.

## 9. Ce que devient le chat

| Usage | Avant | Après |
|---|---|---|
| Parler à quelqu'un devant soi | canal SAY | panneau face à face |
| Parler à la cantonade | canal SAY | inchangé, sans destinataire |
| Groupe, corporation, général, privé | chat | inchangé |
| Relire | journal | inchangé ; les lignes du face à face y vont aussi |

Entrée ouvre la ligne du panneau quand on est face à quelqu'un, celle du chat sinon. Le journal ne garde que les paroles
dites à moins de 25 m, comme les bulles : aujourd'hui il écrit aussi celles de gens trop loin pour être vus.

## 10. Manette, accessibilité, abus

**Manette.** X est déjà « action ». Appui court : aborder. Maintenu : la roue, avec les réponses proposées en premier, au
stick. Pas de nouveau bouton. Au clavier, 1 à 4 choisissent une réponse tant que le panneau est ouvert ; ces touches
servent sinon aux outils, il faut donc les réserver pendant ce temps. L'appui long n'est attendu que si une personne est visée,
pour ne ralentir aucune autre action.

**VR.** Je n'ai pas vu de saisie de texte pour le chat en VR. Réponses proposées et roue y deviennent le moyen principal.

**Accessibilité.** Taille réglable avec l'échelle d'interface existante. Jamais la couleur seule : un signe et un mot. Aucune
réponse à donner dans un temps limité. Appui long remplaçable par deux appuis. Tout texte passe par `localisation.csv`.

**Abus et modération.**

- **Bloqué veut dire bloqué** : bulle, journal, voix et abord masqués chez celui qui bloque. À faire côté client, avec la
  liste lue une fois à la connexion.
- **Ne pas déranger** : réglage du joueur. On ne peut plus l'aborder ; la parole autour de lui continue.
- **Débit** : un abord toutes les 2 s, et un avis par paire de joueurs toutes les 30 s. Les limites de `SayMessage` restent.
- **Signaler** depuis la roue remplit la personne visée ; le joueur choisit le motif.
- **Joueur muet** : je n'ai trouvé aucun contrôle des sanctions du service social sur le canal SAY. À trancher (question 6).
- **Contre les PNJ** : le filtre de parole de la gateway reste. Les réponses proposées y passent aussi.

## 11. Réseau, par couche

| Donnée | Porteur | Quand | Rôle |
|---|---|---|---|
| `dialog.to` (action) | joueur → serveur | à chaque réplique | destinataire ; le PNJ l'envoie déjà |
| `conversation_to` (propriété) | celui qui parle | avec `conversation` | identifiant, ou vide |
| `person_talk` (action) | joueur → serveur | aborder, quitter | `{ sorte, id, village?, on }` |
| `talk_to` (propriété) | joueur | début et fin | qui est face à qui : regard, cercle, « se joindre » |
| `person_answer` (propriété) | joueur | réponse à l'abord | `{ ok, why }`, même forme que `crowd_talk` |
| `attention` (propriété) | PNJ | entendu, réfléchit, rien | le « … » |
| `offer` (propriété) | PNJ | à chaque étape écrite | `{ to, options }` |
| `dialog.choice` (action) | joueur → serveur | réponse choisie | numéro dans l'offre |

| Couche | Travail |
|---|---|
| Client Godot | module « personne visée », panneau, roue, regard, blocage, distance du journal |
| Serveur Godot | vérifier portée, vue (`SightLine`), débit ; publier ; garder l'offre en cours et refuser un numéro inconnu |
| Horizon | déclarer les propriétés dans `player_def.json`, **des deux côtés** (jeu et Horizon). Pas de nouvelle règle |
| Gateway | relayer `conversation_to` et le choix ; deux actes bornés, `Attend` et `Offer`. Aucune mémoire, aucun choix |
| Client PNJ | ne répondre qu'à ce qui lui est adressé ; signaler l'attention avant le modèle ; `label` des choix |

**Compatibilité.** Sans `conversation_to`, le PNJ se comporte comme aujourd'hui. On peut donc déployer dans n'importe quel ordre.

**Coût.**

- Une propriété non déclarée est perdue sans erreur visible : un test doit comparer les propriétés envoyées et `player_def.json`.
- Tout ce tableau est diffusé à ceux qui voient la personne, réponse à l'abord comprise. Rien de secret n'y va.
- Les nouvelles propriétés n'ont pas besoin de 200 m. Un canal à 60 m suffit, le rayon de vue de la gateway
  (`npc/src/gateway/view.rs:23`). À mesurer avant de l'ajouter.
- Ordre de grandeur, calculé et non mesuré : une ligne toutes les 4 s et environ 250 octets par personne qui parle. Avec
  50 personnes qui parlent en vue, environ 3 ko/s par joueur.
- Viser : seulement parmi les gens proches, comme la foule le fait déjà. Aucun corps physique ajouté.
- **Le modèle travaille moins** : une phrase adressée occupe un PNJ, pas tous ceux qui sont à 15 m.

**Rythme des paroles.** L'attente de 4 s fait patienter la phrase du joueur avant que le PNJ l'entende. Proposé : une nouvelle
ligne de joueur remplace la précédente après 1 s. Les PNJ gardent leurs 4 s pour les bulles.

## 12. Options comparées et lots

| Option | Pour | Contre | Effort |
|---|---|---|---|
| A. Chat amélioré : la personne visée devient destinataire | très petit, règle « à qui » | on tape toujours ; rien pour manette ni VR | faible |
| **B. Face à face léger : viser, panneau, roue** | une entrée pour tous, jouable sans clavier, on reste dans le monde | panneau à dessiner, plusieurs couches à toucher | moyen |
| C. Écran de dialogue plein, caméra dédiée | très lisible | coupe du monde, mauvais à plusieurs et entre joueurs | élevé |
| D. Roue seule, sans panneau | rapide, manette | pas de vraie conversation, le modèle ne sert à rien | faible |

**Recommandation : B, en commençant par A.** A est la fondation de B et rien n'est jeté. C ne convient pas à un monde où
d'autres joueurs sont autour. D est inclus dans B.

| Lot | Contenu | Fini quand |
|---|---|---|
| **1. À qui je parle** | personne visée pour joueurs et PNJ ; `to` lu, `conversation_to` publié ; le PNJ non visé se tait ; longueur maximale unique ; `say_rejected` déclaré | voir ci-dessous |
| 2. Il m'a entendu | `attention` avant le modèle, « … », regard, délai de 8 s | le « … » apparaît en moins de 0,3 s, même si le modèle est lent |
| 3. Face à face | abord, panneau, départ, rythme de 1 s ; citoyens par la même entrée, avec leur nom | les trois sortes s'abordent de la même façon, au clavier et à la manette |
| 4. Réponses proposées | `label`, `offer`, `choice` | un dialogue écrit se joue en entier sans clavier |
| 5. Actions entre joueurs | roue : contact, groupe, message, bloquer, signaler ; blocage réel ; ne pas déranger | un joueur bloqué n'est plus vu ni entendu |
| 6. À plusieurs | cercle, « à tous », se joindre | deux joueurs et deux PNJ parlent sans se couper |

**Lot 1 en détail.** Pas de panneau : l'invite montre « À : Karl » quand on ouvre le canal SAY en visant quelqu'un.
Il touche les cinq couches, mais peu dans chacune. Essai avec une dizaine de PNJ :

1. Deux PNJ à moins de 5 m l'un de l'autre. On vise l'un et on parle : lui seul répond, et le journal du client PNJ ne
   montre qu'un seul appel au modèle.
2. On parle sans viser personne : comportement d'aujourd'hui.
3. Une réplique de PNJ de plus de 120 caractères n'est plus perdue.
4. On refait l'essai du joueur couché à 8 m. On note à chaque couche si la ligne est passée, pour trouver la cause.

Tests sans moteur : choix de la personne visée (fonction pure), déclencheur du PNJ, propriétés déclarées.

## 13. Questions à trancher

1. **Panneau ou bulles seules ?** Je propose le panneau, repliable. Il occupe environ un quart de la largeur de l'écran.
2. **Un PNJ non visé peut-il intervenir ?** Je propose non au début. C'est plus sage, et moins cher en modèle.
3. **Un joueur abordé doit-il accepter ?** Je propose un simple avis, sans acceptation, avec « ne pas déranger ».
4. **Peut-on voir qu'une personne est un PNJ ?** Je propose que rien ne le dise avant la roue.
5. **Donner de l'argent en face à face : maintenant ou plus tard ?** Je propose plus tard, avec confirmation.
6. **Une sanction « muet » doit-elle couper la parole en jeu ?** Je propose oui. Il faudra que le serveur de jeu la connaisse.
7. **Combien de citoyens parlent en même temps par serveur ?** Chaque parleur coûte une session PNJ et du modèle. L'exemple
   de la doc en met 6.
8. **Une animation « saluer » est-elle possible ?** Ce serait le geste le plus utilisé.

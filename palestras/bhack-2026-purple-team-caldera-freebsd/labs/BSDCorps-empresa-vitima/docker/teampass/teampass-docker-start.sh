#!/bin/sh
# Script oficial de bootstrap do TeamPass para Docker (nilsteampassnet/TeamPass,
# raiz do repo). Copiado sem alterações: no primeiro start, clona o repo na tag
# fixada por GIT_TAG (ver Dockerfile deste diretório) dentro do volume de
# /var/www/html; nas próximas vezes, só repassa para o entrypoint da imagem
# richarvey/nginx-php-fpm (/start.sh).
# © 2009-2025 Teampass.net, licença GPL-3.0 (texto em LICENSE-GPL-3.0, neste diretório).
# O código é o original; só este cabeçalho de comentários foi acrescentado (2026).
if [ ! -d ${VOL}/.git ];
then
	echo "Initial setup..."
	if [ -z ${GIT_TAG} ]; then
		git init
		git remote add origin $REPO_URL
		git pull
		git checkout master -f
	else
		git init
		git remote add origin $REPO_URL
		git pull
		git checkout $GIT_TAG -f
	fi
	mkdir ${VOL}/sk
	mkdir ${VOL}/includes/libraries/csrfp/log
	chown -Rf nginx:nginx ${VOL}
fi

if [ -f ${VOL}/includes/config/settings.php ] ;
then
	echo "Teampass is ready."
	rm -rf ${VOL}/install
else
	echo "Teampass is not configured yet. Open it in a web browser to run the install process."
	echo "Use ${VOL}/sk for the absolute path of your saltkey."
	echo "When setup is complete, restart this image to remove the install directory."
fi

# Pass off to the image's script
exec /start.sh

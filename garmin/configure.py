#!/usr/bin/env python3
"""Set the deployment's public HTTPS URL before building a sideload PRG."""
import argparse
from pathlib import Path
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET
p=argparse.ArgumentParser();p.add_argument('url');p.add_argument('--stop',default='Hlavní nádraží');a=p.parse_args();u=urlsplit(a.url)
if u.scheme!='https' or not u.hostname or u.query or u.fragment or u.username: p.error('Je nutná HTTPS URL, bez credentials, parametrů a fragmentu.')
xml=Path(__file__).parent/'resources/settings/settings.xml';tree=ET.parse(xml)
for node in tree.findall('./properties/property'):
    if node.get('id')=='apiUrl':node.text=a.url.rstrip('/')
    if node.get('id')=='defaultStop':node.text=a.stop
ET.indent(tree,space='  ');tree.write(xml,encoding='utf-8',xml_declaration=True)
print('Nastaveno:',a.url,'| Výchozí zastávka:',a.stop)

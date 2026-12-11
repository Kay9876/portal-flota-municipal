import {jsPDF} from 'jspdf';
import autoTable from 'jspdf-autotable';

export function exportTablePdf(tableEl, title, fileName) {
    const doc = new jsPDF({orientation: 'landscape'})
    doc.setFontSize(14)
    doc.text(title, 14, 15)
    doc.setFontSize(9)
    doc.text(`Generado el ${new Date().toLocaleString('es-PR', { timeZone: 'America/Puerto_Rico' })}`, 14, 21)
    autoTable(doc, { html: tableEl, startY: 26, styles:{fontSize: 8} })
    doc.save(fileName)
}